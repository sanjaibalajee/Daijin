#!/usr/bin/env python3
"""Builds the shortcuts Daijin offers to add, each with its automation inside.

    python3 Daijin/Shortcuts/make-shortcuts.py

Shortcuts only opens files that Apple has signed, so this sends each one to Apple
through the `shortcuts` tool that comes with macOS. They hold the names of
Daijin's actions and nothing about you. The signed files land in
Daijin/Resources/Shortcuts, which git ignores, and the next build includes them.
Set DEVELOPMENT_TEAM first, in Daijin/Config/Google.local.xcconfig or by choosing a
team in Xcode: Shortcuts tells apps apart by it. Without the files Daijin shows the steps for making each shortcut by hand.

    --unsigned FOLDER   write them there without signing, to look at
"""
import pathlib
import plistlib
import re
import subprocess
import sys
import tempfile
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

BUNDLE = "com.sanjaibalajee.daijin"
APP = pathlib.Path(__file__).resolve().parent.parent
OUTPUT = APP / "Resources" / "Shortcuts"
# One stable ID per automation, so making the files again changes nothing.
NAMESPACE = uuid.UUID("8E0D5C6B-6B0E-4E0B-9C1B-6A1D27C0DA11")


def development_team():
    for file in ("Config/Google.local.xcconfig", "Daijin.xcodeproj/project.pbxproj"):
        path = APP / file
        found = re.search(r"^\s*DEVELOPMENT_TEAM\s*=\s*\"?([A-Z0-9]{10})\b", path.read_text(), re.M) if path.exists() else None
        if found:
            return found[1]
    return None


def stable_id(name):
    return str(uuid.uuid5(NAMESPACE, name)).upper()


def output_of(trigger, detail=None):
    """What the automation hands over, or one detail of it, as a text field."""
    value = {"Type": "TriggerOutput", "TriggerIdentifier": trigger}
    if detail:
        value["Aggrandizements"] = [{"Type": "WFPropertyVariableAggrandizement", "PropertyName": detail}]
    return {
        "Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": value}},
        "WFSerializationType": "WFTextTokenString",
    }


def output_of_action(action_id, name):
    """What an earlier action of the same shortcut made, such as a location."""
    return {
        "Value": {"OutputName": name, "OutputUUID": action_id, "Type": "ActionOutput"},
        "WFSerializationType": "WFTextTokenAttachment",
    }


def daijin_action(team, action_id, intent, parameters):
    return {
        "WFWorkflowActionIdentifier": f"{BUNDLE}.{intent}",
        "WFWorkflowActionParameters": {
            "AppIntentDescriptor": {
                "AppIntentIdentifier": intent, "BundleIdentifier": BUNDLE, "Name": "Daijin", "TeamIdentifier": team,
            },
            "UUID": action_id,
            # Nothing on the lock screen when it runs.
            "ShowWhenRun": False,
            **parameters,
        },
    }


def location_actions(team, name):
    """Where the tap was, handed over after the tap itself is saved.

    Shortcuts stops a shortcut at the first action that fails, and it can't
    always get a location, least of all on a locked iPhone. So the tap is
    recorded first, by an action that needs no location. Only then comes
    Get Current Location, and an action that passes it on.
    """
    current = stable_id(name + ".location")
    return [
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.getcurrentlocation",
            "WFWorkflowActionParameters": {"UUID": current},
        },
        daijin_action(team, stable_id(name + ".location.action"), "AddTapLocationIntent", {
            "location": output_of_action(current, "Current Location"),
        }),
    ]


def shortcut(team, name, trigger, choices, intent, fields, passes_location=False):
    """`choices` has one entry for each automation. Any of them runs the action."""
    actions = [daijin_action(
        team, stable_id(name + ".action"), intent, {field: output_of(trigger, detail) for field, detail in fields.items()},
    )]
    if passes_location:
        actions += location_actions(team, name)
    return {
        "WFWorkflowClientVersion": "4000",
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59511},
        "WFWorkflowTypes": [],
        "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowOutputContentItemClasses": [],
        "WFWorkflowImportQuestions": [],
        "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowTriggers": [{
            "WFTriggerIdentifier": trigger,
            "WFTriggerUUID": stable_id(f"{name}.trigger.{number}"),
            "WFTriggerSerializedParameters": parameters,
        } for number, parameters in enumerate(choices)],
        "WFWorkflowActions": actions,
    }


def containing(key, detail, text):
    """Only messages whose `detail` contains `text`."""
    return {key: {
        "Value": {
            "WFActionParameterFilterPrefix": 1,
            "WFActionParameterFilterTemplates": [
                {"Operator": 1, "Property": detail, "Removable": False, "Values": {"Text": text}},
            ],
            "WFContentPredicateBoundedDate": False,
        },
        "WFSerializationType": "WFContentPredicateTableTemplate",
    }}


BANKS = ["Axis", "HSBC"]
WALLET = {"SelectedApps": {"BundleIdentifier": "com.apple.Passbook", "Name": "Wallet", "TeamIdentifier": "0000000000"}}
NOTICE = {"body": "Body", "heading": "Title", "subtitle": "Subtitle"}

# The names are what Shortcuts shows. `ShortcutSetup.swift` looks for them.
SHORTCUTS = {
    "Daijin Apple Pay": (
        "WFWalletTransactionTrigger", [{}], "RecordWalletTapIntent",
        {"amount": "Amount", "merchant": "Merchant", "card": "Card or Pass"},
        # The place of the photo that follows is found from where the tap was.
        True,
    ),
    "Daijin Wallet": ("WFNotificationTrigger", [WALLET], "AddWalletNotificationIntent", NOTICE),
    # The bank's app is chosen in Shortcuts.
    "Daijin Bank App": ("WFNotificationTrigger", [{}], "AddBankNotificationIntent", {**NOTICE, "source": "App"}),
    "Daijin SMS": (
        "WFMessageTrigger", [containing("WFMessageConditions", "Message", bank) for bank in BANKS], "AddBankSMSIntent",
        {"message": "Content", "sender": "Sender"},
    ),
    "Daijin Mail": (
        "WFEmailTrigger", [containing("WFEmailConditions", "Subject", bank) for bank in BANKS], "AddBankEmailIntent",
        {"body": "Content", "sender": "Sender", "subject": "Subject"},
    ),
}


def write(folder, team):
    folder.mkdir(parents=True, exist_ok=True)
    for name, parts in SHORTCUTS.items():
        with open(folder / f"{name}.shortcut", "wb") as file:
            plistlib.dump(shortcut(team, name, *parts), file, fmt=plistlib.FMT_BINARY)


def sign(source, target):
    """Returns what went wrong, or None. Apple's service sometimes fails once, so it tries three times."""
    for attempt in range(3):
        time.sleep(attempt * 3)
        try:
            result = subprocess.run(
                ["shortcuts", "sign", "--mode", "anyone", "--input", source, "--output", target],
                capture_output=True, text=True, timeout=45,
            )
        except subprocess.TimeoutExpired:
            problem = "It took too long."
            continue
        # It prints harmless warnings, so only a failure is worth showing.
        if result.returncode == 0 and target.exists():
            print("Signed", source.stem, flush=True)
            return None
        problem = result.stderr.strip()
    return f"Couldn't sign {source.name}. Signing needs the internet.\n{problem}"


def main(arguments):
    if arguments[:1] == ["--unsigned"] and len(arguments) == 2:
        return write(pathlib.Path(arguments[1]), development_team() or "None")
    if arguments:
        sys.exit(__doc__)
    team = development_team()
    if not team:
        sys.exit("Set DEVELOPMENT_TEAM in Daijin/Config/Google.local.xcconfig, or choose a team in Xcode, first.")
    with tempfile.TemporaryDirectory() as folder:
        unsigned, signed = pathlib.Path(folder, "unsigned"), pathlib.Path(folder, "signed")
        signed.mkdir()
        write(unsigned, team)
        files = sorted(unsigned.iterdir())
        with ThreadPoolExecutor(len(files)) as pool:
            problems = [problem for problem in pool.map(lambda file: sign(file, signed / file.name), files) if problem]
        if problems:
            sys.exit("\n".join(problems))
        # Only once all of them worked.
        OUTPUT.mkdir(parents=True, exist_ok=True)
        for file in signed.iterdir():
            (OUTPUT / file.name).write_bytes(file.read_bytes())
    print("Now build Daijin again.")


if __name__ == "__main__":
    main(sys.argv[1:])
