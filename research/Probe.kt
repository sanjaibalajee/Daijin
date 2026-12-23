import com.pennywiseai.parser.core.bank.BankParserFactory

// Input comes from the synthetic cases in probe.cjs.
fun main() {
    generateSequence(::readLine).forEach { line ->
        val (sender, body, timestamp) = line.split('\t')
        val tx = BankParserFactory.parse(body.replace("\\n", "\n"), sender, timestamp.toLong())
        println(if (tx == null) "-" else listOf(tx.amount, tx.type, tx.merchant,
            tx.reference, tx.accountLast4, tx.currency).joinToString("\t") { it?.toString().orEmpty() })
    }
}
