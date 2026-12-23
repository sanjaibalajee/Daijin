#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root="${1:-../../.research-repos}"
good="$root/goodToNote"
money="$root/firefly-money"
test "$(git -C "$good" rev-parse HEAD)" = 52286e4124f007e3902942dba65a24bc2e3c9c5d
test "$(git -C "$money" rev-parse HEAD)" = b4cb5c19960925fe2d01b267e2e437278ef9ee0a
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bundle="$work/WalletProbe.app/Contents"
mkdir -p "$bundle/MacOS"
cat > "$bundle/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleName</key><string>WalletProbe</string>
<key>CFBundleIdentifier</key><string>local.expense27.WalletProbe</string>
<key>CFBundleExecutable</key><string>WalletProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -parse-as-library -target arm64-apple-macos14.0 WalletProbe.swift \
    "$good"/GoodToNote/{Enums,Category,Transaction,RecurringRule,MerchantMapping,AppSettings,SmsTemplate,MerchantMemory,CurrencyCatalog,AmountParser,CurrencyConverter,FXRateProviding,FXRateCache,StatsModels,UOBMessageParser,AppModelContainer,DateParser,SmsExtractor,SmsTemplateCompiler,SmsTemplateMatcher,SmsRecognitionRuntime,IngestWalletTransactionIntent,DuplicateDetector}.swift \
    -o "$bundle/MacOS/WalletProbe"
offline='(version 1)(allow default)(deny network-outbound)'
echo "GoodToNote · SwiftData in memory"
sandbox-exec -p "$offline" "$bundle/MacOS/WalletProbe"
echo "Firefly Money · simulated Firefly API"
sandbox-exec -p "$offline" node firefly-probe.mjs "$money/app/ingest.js"
