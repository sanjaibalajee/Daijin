import Foundation
import GRDB

enum LedgerSchema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1.ledger") { db in
            // STRICT tables reject a floating-point amount at the storage layer.
            try db.execute(sql: """
                CREATE TABLE ledgerInfo (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    kind TEXT NOT NULL CHECK (kind IN ('personal', 'demo')),
                    referenceDate TEXT,
                    weeklyLimitMinor INTEGER CHECK (weeklyLimitMinor > 0),
                    createdAt TEXT NOT NULL
                ) STRICT;

                CREATE TABLE account (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    issuer TEXT,
                    lastFour TEXT CHECK (lastFour IS NULL OR lastFour GLOB '[0-9][0-9][0-9][0-9]'),
                    openingBalanceMinor INTEGER NOT NULL,
                    isArchived INTEGER NOT NULL,
                    createdAt TEXT NOT NULL
                ) STRICT;

                CREATE TABLE category (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    symbol TEXT NOT NULL,
                    isFlexible INTEGER NOT NULL,
                    sortOrder INTEGER NOT NULL
                ) STRICT;

                CREATE TABLE ledgerEntry (
                    id TEXT PRIMARY KEY NOT NULL,
                    accountID TEXT NOT NULL REFERENCES account(id) ON DELETE RESTRICT,
                    kind TEXT NOT NULL,
                    lifecycle TEXT NOT NULL,
                    amountMinor INTEGER NOT NULL CHECK (amountMinor <> 0),
                    currencyCode TEXT NOT NULL,
                    originalAmountMinor INTEGER,
                    originalCurrencyCode TEXT,
                    merchantName TEXT NOT NULL,
                    merchantKey TEXT NOT NULL,
                    categoryID TEXT REFERENCES category(id) ON DELETE SET NULL,
                    categorySource TEXT,
                    paymentMethod TEXT NOT NULL,
                    note TEXT NOT NULL,
                    occurredAt TEXT NOT NULL,
                    postedAt TEXT,
                    createdAt TEXT NOT NULL,
                    updatedAt TEXT NOT NULL,
                    isSample INTEGER NOT NULL,
                    CHECK (kind NOT IN ('purchase', 'fee', 'unresolved') OR amountMinor < 0),
                    CHECK (kind NOT IN ('refund', 'income') OR amountMinor > 0)
                ) STRICT;
                CREATE INDEX ledgerEntry_occurredAt ON ledgerEntry(occurredAt);
                CREATE INDEX ledgerEntry_merchantKey ON ledgerEntry(merchantKey);
                CREATE INDEX ledgerEntry_accountID ON ledgerEntry(accountID);

                CREATE TABLE observation (
                    id TEXT PRIMARY KEY NOT NULL,
                    entryID TEXT NOT NULL REFERENCES ledgerEntry(id) ON DELETE CASCADE,
                    source TEXT NOT NULL,
                    transport TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    referenceKind TEXT,
                    referenceValue TEXT,
                    amountMinor INTEGER NOT NULL,
                    currencyCode TEXT NOT NULL,
                    merchantText TEXT NOT NULL,
                    status TEXT NOT NULL,
                    eventAt TEXT NOT NULL,
                    receivedAt TEXT NOT NULL,
                    parserVersion TEXT NOT NULL,
                    matchReason TEXT,
                    UNIQUE (source, sourceScope, sourceItemID)
                ) STRICT;
                CREATE INDEX observation_entryID ON observation(entryID);

                CREATE TABLE entryLink (
                    id TEXT PRIMARY KEY NOT NULL,
                    kind TEXT NOT NULL,
                    fromEntryID TEXT NOT NULL REFERENCES ledgerEntry(id) ON DELETE CASCADE,
                    toEntryID TEXT NOT NULL REFERENCES ledgerEntry(id) ON DELETE CASCADE,
                    state TEXT NOT NULL,
                    createdAt TEXT NOT NULL,
                    UNIQUE (kind, fromEntryID, toEntryID),
                    CHECK (fromEntryID <> toEntryID)
                ) STRICT;
                CREATE INDEX entryLink_toEntryID ON entryLink(toEntryID);

                CREATE TABLE entryOverride (
                    entryID TEXT NOT NULL REFERENCES ledgerEntry(id) ON DELETE CASCADE,
                    field TEXT NOT NULL,
                    createdAt TEXT NOT NULL,
                    PRIMARY KEY (entryID, field) ON CONFLICT REPLACE
                ) STRICT;

                CREATE TABLE merchantRule (
                    merchantKey TEXT PRIMARY KEY NOT NULL CHECK (merchantKey <> ''),
                    merchantName TEXT NOT NULL,
                    categoryID TEXT NOT NULL REFERENCES category(id) ON DELETE CASCADE,
                    createdAt TEXT NOT NULL
                ) STRICT;
                """)
        }
        migrator.registerMigration("v2.sources") { db in
            try db.execute(sql: """
                ALTER TABLE observation ADD COLUMN needsCheck INTEGER NOT NULL DEFAULT 0;
                CREATE INDEX observation_reference ON observation(referenceKind, referenceValue);

                -- One connected mailbox per source. `sessionID` changes whenever
                -- the user stops or disconnects, which refuses late writes.
                CREATE TABLE sourceConnection (
                    source TEXT PRIMARY KEY NOT NULL,
                    sourceScope TEXT NOT NULL,
                    label TEXT NOT NULL,
                    sessionID TEXT NOT NULL,
                    hasImported INTEGER NOT NULL,
                    checkpoint TEXT,
                    completedThrough TEXT,
                    lastSuccessAt TEXT,
                    problem TEXT,
                    connectedAt TEXT NOT NULL
                ) STRICT;

                -- Every item already dealt with, and a reason code. No content.
                CREATE TABLE sourceItem (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    outcome TEXT NOT NULL,
                    parserVersion TEXT NOT NULL,
                    processedAt TEXT NOT NULL,
                    PRIMARY KEY (source, sourceScope, sourceItemID)
                ) STRICT;

                -- The user's answer to "which account is this card?".
                CREATE TABLE accountBinding (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    issuer TEXT NOT NULL,
                    instrument TEXT NOT NULL,
                    digits TEXT NOT NULL,
                    accountID TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
                    createdAt TEXT NOT NULL,
                    PRIMARY KEY (source, sourceScope, issuer, instrument, digits)
                ) STRICT;

                -- Payments waiting for that answer. Parsed fields only.
                CREATE TABLE heldObservation (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    issuer TEXT NOT NULL,
                    instrument TEXT NOT NULL,
                    digits TEXT NOT NULL,
                    candidate TEXT NOT NULL,
                    PRIMARY KEY (source, sourceScope, sourceItemID)
                ) STRICT;
                """)
        }
        migrator.registerMigration("v3.wallet") { db in
            try db.execute(sql: """
                -- The card the user chose for Apple Pay. Other sources leave it empty.
                ALTER TABLE sourceConnection ADD COLUMN accountID TEXT REFERENCES account(id) ON DELETE RESTRICT;

                -- Payments whose amount is missing or unclear. They count nowhere
                -- until the user fills it in.
                CREATE TABLE paymentDraft (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    accountID TEXT REFERENCES account(id) ON DELETE RESTRICT,
                    merchantText TEXT NOT NULL,
                    eventAt TEXT NOT NULL,
                    receivedAt TEXT NOT NULL,
                    parserVersion TEXT NOT NULL,
                    PRIMARY KEY (source, sourceScope, sourceItemID)
                ) STRICT;
                """)
        }
        migrator.registerMigration("v4.statements") { db in
            try db.execute(sql: """
                -- One imported file. The file itself is never kept.
                CREATE TABLE statementImport (
                    id TEXT PRIMARY KEY NOT NULL,
                    accountID TEXT NOT NULL REFERENCES account(id) ON DELETE RESTRICT,
                    fingerprint TEXT NOT NULL UNIQUE,
                    layout TEXT NOT NULL,
                    periodStart TEXT,
                    periodEnd TEXT,
                    rowCount INTEGER NOT NULL,
                    openingMinor INTEGER,
                    closingMinor INTEGER,
                    problems TEXT NOT NULL,
                    importedAt TEXT NOT NULL
                ) STRICT;
                CREATE INDEX statementImport_accountID ON statementImport(accountID);

                -- Every row that was read, in parsed fields only, and what became of
                -- it. Its evidence is the observation with the import as scope and
                -- the ordinal as item.
                CREATE TABLE statementRow (
                    importID TEXT NOT NULL REFERENCES statementImport(id) ON DELETE CASCADE,
                    ordinal INTEGER NOT NULL,
                    day TEXT NOT NULL,
                    amountMinor INTEGER NOT NULL,
                    signature TEXT NOT NULL,
                    outcome TEXT NOT NULL CHECK (outcome IN ('placed', 'question', 'covered')),
                    -- The same row in an overlapping statement.
                    coveredByImportID TEXT,
                    coveredByOrdinal INTEGER,
                    -- The purchase a question is about.
                    suggestedEntryID TEXT REFERENCES ledgerEntry(id) ON DELETE SET NULL,
                    -- What the purchase was taken for before this row named it.
                    replacedKind TEXT,
                    candidate TEXT NOT NULL,
                    PRIMARY KEY (importID, ordinal)
                ) STRICT;
                CREATE INDEX statementRow_coveredBy ON statementRow(coveredByImportID, coveredByOrdinal);
                CREATE INDEX statementRow_suggestedEntryID ON statementRow(suggestedEntryID);
                """)
        }
        return migrator
    }

    /// Categories and the cash account every ledger needs to be usable at once.
    static func insertEssentials(_ db: Database, now: Date) throws {
        for category in SpendingCategory.builtIn {
            try category.insert(db)
        }
        try Account.defaultCash(createdAt: now).insert(db)
    }

    static func deleteAllRecords(_ db: Database) throws {
        for table in ["statementRow", "statementImport", "paymentDraft", "heldObservation", "accountBinding", "sourceItem", "sourceConnection", "entryLink", "entryOverride", "observation", "merchantRule", "ledgerEntry", "account", "category"] {
            try db.execute(sql: "DELETE FROM \(table)")
        }
    }
}
