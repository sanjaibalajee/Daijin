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
        migrator.registerMigration("v5.messages") { db in
            try db.execute(sql: """
                -- One connection per channel instead of per source: Gmail and the
                -- Mail automation both bring in email, and each is turned off by
                -- itself. The channels that exist so far are named after their source.
                CREATE TABLE newSourceConnection (
                    channel TEXT PRIMARY KEY NOT NULL,
                    sourceScope TEXT NOT NULL,
                    label TEXT NOT NULL,
                    sessionID TEXT NOT NULL,
                    hasImported INTEGER NOT NULL,
                    checkpoint TEXT,
                    completedThrough TEXT,
                    lastSuccessAt TEXT,
                    problem TEXT,
                    connectedAt TEXT NOT NULL,
                    accountID TEXT REFERENCES account(id) ON DELETE RESTRICT
                ) STRICT;
                INSERT INTO newSourceConnection
                    SELECT source, sourceScope, label, sessionID, hasImported, checkpoint, completedThrough,
                        lastSuccessAt, problem, connectedAt, accountID
                    FROM sourceConnection;
                DROP TABLE sourceConnection;
                ALTER TABLE newSourceConnection RENAME TO sourceConnection;
                """)
        }
        migrator.registerMigration("v6.guidance") { db in
            try db.execute(sql: """
                -- What the user set for a category's week. Daijin never adds one.
                CREATE TABLE categoryTarget (
                    categoryID TEXT PRIMARY KEY NOT NULL REFERENCES category(id) ON DELETE CASCADE,
                    weeklyMinor INTEGER NOT NULL CHECK (weeklyMinor > 0)
                ) STRICT;

                -- How far back a mailbox has been read.
                ALTER TABLE sourceConnection ADD COLUMN coveredFrom TEXT;
                """)
        }
        migrator.registerMigration("v7.shops") { db in try refreshMerchants(db) }
        migrator.registerMigration("v8.budget") { db in
            try db.execute(sql: """
                -- One row per change, so a past month keeps the budget it had. No
                -- amount: turned off from that month on.
                CREATE TABLE monthlyBudget (
                    firstMonth INTEGER PRIMARY KEY CHECK (firstMonth BETWEEN 100001 AND 999912),
                    amountMinor INTEGER CHECK (amountMinor > 0)
                ) STRICT;
                """)
        }
        migrator.registerMigration("v9.cards") { db in
            try db.execute(sql: """
                -- What a bank printed beside a payment about the card's limit. Found
                -- through the evidence with the same three keys, never by itself.
                CREATE TABLE cardSnapshot (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    availableMinor INTEGER,
                    limitMinor INTEGER,
                    owedMinor INTEGER,
                    PRIMARY KEY (source, sourceScope, sourceItemID)
                ) STRICT;

                -- Agreed to by the user. One limit can cover several cards.
                CREATE TABLE creditLimit (
                    id TEXT PRIMARY KEY NOT NULL,
                    amountMinor INTEGER NOT NULL CHECK (amountMinor > 0),
                    origin TEXT NOT NULL CHECK (origin IN ('bank', 'user')),
                    confirmedAt TEXT NOT NULL
                ) STRICT;
                CREATE TABLE creditLimitCard (
                    accountID TEXT PRIMARY KEY NOT NULL REFERENCES account(id) ON DELETE CASCADE,
                    limitID TEXT NOT NULL REFERENCES creditLimit(id) ON DELETE CASCADE
                ) STRICT;
                CREATE TABLE refusedLimit (
                    accountID TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
                    amountMinor INTEGER NOT NULL,
                    PRIMARY KEY (accountID, amountMinor)
                ) STRICT;

                -- One per card and due date. Whether it is paid is worked out from
                -- repayments and never stored.
                CREATE TABLE cardBill (
                    id TEXT PRIMARY KEY NOT NULL,
                    accountID TEXT REFERENCES account(id) ON DELETE CASCADE,
                    issuer TEXT,
                    digits TEXT,
                    totalMinor INTEGER NOT NULL CHECK (totalMinor > 0),
                    minimumMinor INTEGER CHECK (minimumMinor >= 0),
                    dueAt TEXT NOT NULL,
                    issuedAt TEXT,
                    state TEXT NOT NULL CHECK (state IN ('proposed', 'confirmed', 'dismissed')),
                    updatedAt TEXT NOT NULL,
                    UNIQUE (accountID, dueAt)
                ) STRICT;
                CREATE TABLE cardBillSource (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    billID TEXT NOT NULL REFERENCES cardBill(id) ON DELETE CASCADE,
                    PRIMARY KEY (source, sourceScope, sourceItemID)
                ) STRICT;
                CREATE INDEX cardBillSource_billID ON cardBillSource(billID);

                -- A mailbox connected before Daijin kept this was read from 30 days
                -- back. The first one kept afterwards was only that of a later check,
                -- which looks again at the two days before it.
                UPDATE sourceConnection SET coveredFrom = strftime('%Y-%m-%d %H:%M:%f', connectedAt, '-30 days')
                    WHERE channel = 'email' AND hasImported = 1 AND (coveredFrom IS NULL OR coveredFrom > strftime('%Y-%m-%d %H:%M:%f', connectedAt, '-3 days'));
                """)
        }
        migrator.registerMigration("v10.visits") { db in
            try db.execute(sql: """
                -- Which entry stands behind a visit in the journal, a separate file.
                -- All the ledger knows of a visit is its made-up identifier.
                CREATE TABLE visitLink (
                    visitID TEXT PRIMARY KEY NOT NULL,
                    entryID TEXT NOT NULL REFERENCES ledgerEntry(id) ON DELETE CASCADE,
                    -- The tap or message the visit was captured from, if any.
                    sourceItemID TEXT,
                    createdAt TEXT NOT NULL
                ) STRICT;
                CREATE INDEX visitLink_entryID ON visitLink(entryID);
                """)
        }
        migrator.registerMigration("v11.answers") { db in
            try db.execute(sql: """
                CREATE INDEX observation_sourceItemID ON observation(sourceItemID);

                -- What was reported of payments the user deleted, so another
                -- source doesn't bring them back. Dropped after 30 days.
                CREATE TABLE deletedPayment (
                    source TEXT NOT NULL,
                    sourceScope TEXT NOT NULL,
                    sourceItemID TEXT NOT NULL,
                    -- Gone, and only says which reports were of one payment.
                    entryID TEXT NOT NULL,
                    accountID TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
                    amountMinor INTEGER NOT NULL,
                    currencyCode TEXT NOT NULL,
                    merchantText TEXT NOT NULL,
                    status TEXT NOT NULL,
                    eventAt TEXT NOT NULL,
                    hasPrintedTime INTEGER NOT NULL,
                    referenceKind TEXT,
                    referenceValue TEXT,
                    deletedAt TEXT NOT NULL,
                    PRIMARY KEY (source, sourceScope, sourceItemID)
                ) STRICT;
                CREATE INDEX deletedPayment_entryID ON deletedPayment(entryID);
                CREATE INDEX deletedPayment_amountMinor ON deletedPayment(amountMinor);

                -- What payments to a person or a UPI ID always are. Without a
                -- category the money stays the user's own.
                CREATE TABLE payeeRule (
                    payeeKey TEXT PRIMARY KEY NOT NULL CHECK (payeeKey <> ''),
                    payeeName TEXT NOT NULL,
                    categoryID TEXT REFERENCES category(id) ON DELETE CASCADE,
                    createdAt TEXT NOT NULL
                ) STRICT;

                -- Payments and shops the user said are no visits.
                CREATE TABLE notVisit (
                    entryID TEXT PRIMARY KEY NOT NULL REFERENCES ledgerEntry(id) ON DELETE CASCADE,
                    createdAt TEXT NOT NULL
                ) STRICT;
                CREATE TABLE shopWithoutVisits (
                    merchantKey TEXT PRIMARY KEY NOT NULL CHECK (merchantKey <> ''),
                    merchantName TEXT NOT NULL,
                    createdAt TEXT NOT NULL
                ) STRICT;
                """)
        }
        migrator.registerMigration("v12.taken-back") { db in
            try db.execute(sql: """
                -- What a bank calls a card or account Daijin made by itself and the
                -- user took back. The next payment asks instead of making it again.
                CREATE TABLE refusedAccount (
                    issuer TEXT NOT NULL,
                    instrument TEXT NOT NULL,
                    digits TEXT NOT NULL,
                    PRIMARY KEY (issuer, instrument, digits)
                ) STRICT;

                -- An overdue bill the user doesn't want at the top of Money any more.
                ALTER TABLE cardBill ADD COLUMN putAwayAt TEXT;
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
        for table in ["refusedAccount", "deletedPayment", "payeeRule", "notVisit", "shopWithoutVisits", "visitLink", "cardBillSource", "cardBill", "refusedLimit", "creditLimitCard", "creditLimit", "cardSnapshot", "monthlyBudget", "categoryTarget", "statementRow", "statementImport", "paymentDraft", "heldObservation", "accountBinding", "sourceItem", "sourceConnection", "entryLink", "entryOverride", "observation", "merchantRule", "ledgerEntry", "account", "category"] {
            try db.execute(sql: "DELETE FROM \(table)")
        }
    }
}
