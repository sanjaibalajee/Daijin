"""Run against statementparser 82858d9 using generated PDFs with fictional rows."""

from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory

import pymupdf
from statementparser.core.detector import detect_bank
from statementparser.core.engine import StatementEngine
from statementparser.core.exceptions import ParseError, UnsupportedBankError
from statementparser.features.upi_parser import parse_upi_narration
from statementparser.parsers.registry import list_parsers

HEADER = ("Date", "Particulars", "Debit", "Credit", "Balance")
PURCHASE = ("01-12-2026", "UPI-P2M-600000000001-TEST PINEDALE", "10.00", "", "90.00")


def write_pdf(path, *tables):
    columns = (35, 120, 405, 485, 565, 645)
    top, row_height = 90, 24
    with pymupdf.open() as doc:
        for table in tables:
            page = doc.new_page(width=680)
            page.insert_text((35, 47), "Axis Bank - synthetic probe", fontsize=11)
            for y in range(top, top + (len(table) + 1) * row_height, row_height):
                page.draw_line((columns[0], y), (columns[-1], y))
            for x in columns:
                page.draw_line((x, top), (x, top + len(table) * row_height))
            for index, row in enumerate(table):
                for x, cell in zip(columns, row):
                    if cell:
                        page.insert_text((x + 4, top + index * row_height + 16), cell, fontsize=9)
        doc.save(str(path))


def main():
    engine = StatementEngine()
    with TemporaryDirectory(prefix="sol-synthetic-statements-") as directory:
        path = Path(directory) / "synthetic.pdf"

        def parse(*tables):
            write_pdf(path, *tables)
            return engine.parse(str(path))

        statement = parse([
            HEADER,
            PURCHASE,
            ("01-12-2026", "UPI-P2M-600000000002-TEST PINEDALE", "10.00", "", "80.00"),
            ("02-12-2026", "REFUND TEST PINEDALE", "", "5.00", "85.00"),
        ])
        assert [txn.amount for txn in statement.transactions] == [-10, -10, 5]
        assert statement.balance_verification.is_valid
        assert statement.transactions[0].upi.upi_ref == "600000000001"
        assert statement.transactions[0].upi.merchant == "P2M"
        assert statement.transactions[0].category.value == "Transfer"
        print("reference: repeated debits and credit kept, P2M named as merchant and categorized Transfer")

        statement = parse([
            ("Date", "Description", "Debit", "Credit", "Balance"),
            PURCHASE,
            ("02-12-2026", "REFUND TEST PINEDALE", "", "5.00", "95.00"),
        ])
        assert len(statement.transactions) == 1 and statement.balance_verification.is_valid
        print("Description header: credit dropped silently, remaining balance marked valid")

        statement = parse([HEADER, PURCHASE, ("02-12-2026", "TEST SHOP", "bad", "", "85.00")])
        assert len(statement.transactions) == 1 and statement.balance_verification.is_valid
        print("malformed amount: row dropped silently, remaining balance marked valid")

        statement = parse([HEADER, PURCHASE], [("02-12-2026", "TEST SHOP", "5.00", "", "85.00")])
        assert len(statement.transactions) == 1 and statement.balance_verification.is_valid
        print("missing next-page header: page dropped silently, remaining balance marked valid")

        statement = parse([
            HEADER,
            PURCHASE,
            ("02-12-2026", "TEST SHOP", "5.00", "", ""),
            ("03-12-2026", "TEST SHOP", "2.00", "", "82.00"),
        ])
        balance = statement.balance_verification
        assert balance.is_valid and balance.expected_closing == 83 and balance.closing_balance == 82
        print("missing middle balance: expected 83, actual 82, valid True")

        statement = parse([HEADER, ("01-12-2026", "TEST SHOP", "10.00", "", "5.00 DR")])
        balance = statement.balance_verification
        assert balance.is_valid and balance.closing_balance == Decimal("5.00")
        print("debit running balance: 5.00 DR becomes positive 5.00")

        try:
            parse([
                ("Transaction Date", "Description", "Amount"),
                ("01-12-2026", "TEST SHOP", "10.00 DR"),
            ])
        except ParseError:
            print("single Amount column: whole card-shaped table rejected")
        else:
            raise AssertionError("expected single Amount column to fail")

    upi = parse_upi_narration("UPI/P2M/600000000003/TESTX CAFE")
    assert upi and upi.upi_ref is None
    print("slash-delimited UPI: reference missing")

    assert "HSBC" not in list_parsers()
    try:
        detect_bank("HSBC India - synthetic probe")
    except UnsupportedBankError:
        print("HSBC India: no detector match or registered parser")
    else:
        raise AssertionError("expected HSBC India to be unsupported")


if __name__ == "__main__":
    main()
