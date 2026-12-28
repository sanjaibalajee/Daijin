import DaijinCore
import SwiftUI

/// The shortcut that brings in one source, with its automation inside. Only a
/// build made after `Shortcuts/make-shortcuts.py` has them; without one the steps
/// explain how to make it by hand.
private enum ReadyShortcut {
    static func file(for channel: SourceChannel) -> URL? {
        // Automations travel inside a shortcut since iOS 27.
        guard #available(iOS 27, *) else { return nil }
        return Bundle.main.url(forResource: name(channel), withExtension: "shortcut")
    }

    private static func name(_ channel: SourceChannel) -> String {
        switch channel {
        case .wallet: "Daijin Apple Pay"
        case .walletNotice: "Daijin Wallet"
        case .bankNotice: "Daijin Bank App"
        case .sms: "Daijin SMS"
        case .mail, .email: "Daijin Mail"
        }
    }
}

/// The steps that connect one source to an automation in Shortcuts.
struct ShortcutSteps: View {
    var channel: SourceChannel

    var body: some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in SetupStep(index + 1, step) }
    }

    private var steps: [String] {
        if ReadyShortcut.file(for: channel) != nil { return ready }
        return if #available(iOS 27, *) { byHand } else { byHandBefore27 }
    }

    private var ready: [String] {
        let add = "Tap Add to Shortcuts, choose Shortcuts, then Add Shortcut"
        let turnOn = "Tap the arrow in the first box and turn on Automation"
        switch channel {
        case .wallet:
            return [add, "Tap Edit. With more than one card in Wallet, change Any Card to this one", turnOn]
        case .bankNotice:
            return [add, "Tap Edit, then App, and choose your bank’s app", turnOn]
        case .sms, .mail, .email:
            return [add, "Tap Edit", "Tap the arrow in the Axis box and turn on Automation. Do the same for HSBC"]
        case .walletNotice:
            return [add, "Tap Edit", turnOn]
        }
    }

    private var byHand: [String] {
        let new = "In Shortcuts, tap +, then Edit and Automation"
        switch channel {
        case .wallet:
            return [
                "\(new), and choose Wallet", "Change Any Card to this one", "Add the action Record Wallet tap",
                "Fill in Amount, Merchant and Card from the variable Transaction",
            ]
        case .walletNotice:
            return [
                "\(new), and choose Notification", "Pick the app Wallet", "Add the action Add Wallet notification",
                "Set Text to the variable Notification, then tap it and choose Body. Do the same for Title",
            ]
        case .bankNotice:
            return [
                "\(new), and choose Notification", "Pick your bank’s app", "Add the action Add bank app notification",
                "Set Text to the variable Notification, then tap it and choose Body. Do the same for Title",
            ]
        case .sms:
            return [
                "\(new), and choose Message", "Change Sender to Message, and enter your bank’s name",
                "Add the action Add bank SMS", "Set Message to the variable Message, then tap it and choose Content",
            ]
        case .mail, .email:
            return [
                "\(new), and choose Email", "Enter your bank’s address as the sender", "Add the action Add bank email",
                "Set Body to the variable Email, then tap it and choose Content. Fill in Sender the same way",
            ]
        }
    }

    private var byHandBefore27: [String] {
        let new = "In Shortcuts, open Automation, tap + and choose"
        switch channel {
        case .wallet:
            return [
                "\(new) Transaction", "Pick only this card, then Run Immediately", "Add the action Record Wallet tap",
                "Fill in Amount, Merchant and Card from Shortcut Input",
            ]
        case .sms:
            return [
                "\(new) Message", "Enter your bank’s name under Message Contains, then Run Immediately",
                "Add the action Add bank SMS", "Set Message to Shortcut Input",
            ]
        case .mail, .email:
            return [
                "\(new) Email", "Enter your bank’s address under Sender, then Run Immediately",
                "Add the action Add bank email", "Set Body and Sender from Shortcut Input",
            ]
        // Sources offers these only from iOS 27.
        case .walletNotice, .bankNotice:
            return []
        }
    }
}

/// Hands the ready shortcut over, or opens Shortcuts to make it by hand.
struct ShortcutButton: View {
    var channel: SourceChannel
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let file = ReadyShortcut.file(for: channel) {
            ShareLink(item: file) { WideLabel("Add to Shortcuts") }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("add-shortcut")
        } else {
            WideButton("Open Shortcuts") {
                if let url = URL(string: "shortcuts://") { openURL(url) }
            }
        }
    }
}
