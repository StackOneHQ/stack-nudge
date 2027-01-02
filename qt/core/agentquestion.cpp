#include "agentquestion.h"

#include <QRegularExpression>
#include <QStringList>

namespace {

// The last line of prose. A trailing code block is skipped, since a reply that
// asks "Shall I run this?" above the command still asks it.
QString closingLine(const QString &reply)
{
    static const QRegularExpression newline(QStringLiteral("\\r\\n|\\n|\\r"));
    QStringList lines = reply.split(newline);
    for (QString &line : lines)
        line = line.trimmed();

    while (!lines.isEmpty()) {
        const QString last = lines.last();
        if (last.isEmpty()) {
            lines.removeLast();
        } else if (last.startsWith(QLatin1String("```"))) {
            lines.removeLast();
            while (!lines.isEmpty() && !lines.last().startsWith(QLatin1String("```")))
                lines.removeLast();
            // A closing fence with no opener: the reply was cut mid-block.
            if (lines.isEmpty())
                return {};
            lines.removeLast();
        } else {
            return last;
        }
    }
    return {};
}

// List markers, emphasis and wrapping punctuation would hide the closing "?".
QString strippedMarkup(QString text)
{
    for (const char *marker : {"> ", "- ", "* ", "+ "}) {
        if (text.startsWith(QLatin1String(marker)))
            text.remove(0, 2);
    }
    static const QRegularExpression numbered(QStringLiteral("^\\d+[.)] "));
    text.remove(numbered);

    static const QString wrapping = QStringLiteral("*_`\"'\u201C\u201D\u2018\u2019()[]");
    const auto wraps = [](QChar c) { return c.isSpace() || wrapping.contains(c); };
    while (!text.isEmpty() && wraps(text.front()))
        text.remove(0, 1);
    while (!text.isEmpty() && wraps(text.back()))
        text.chop(1);
    return text;
}

// "Done, tests pass. Want me to raise the PR?" shows the question alone.
QString lastSentence(const QString &text)
{
    static const QRegularExpression boundary(QStringLiteral("[.!?:]\\s"));
    const qsizetype at = text.chopped(1).lastIndexOf(boundary);
    return at < 0 ? text : text.mid(at + 2).trimmed();
}

}

QString AgentQuestion::question(const QString &reply)
{
    const QString text = strippedMarkup(closingLine(reply));
    if (!text.endsWith(QLatin1Char('?')))
        return {};
    const QString sentence = lastSentence(text);
    if (sentence.size() <= 1)
        return {};
    if (sentence.size() <= maxLength)
        return sentence;
    return sentence.left(maxLength - 1).trimmed() + QChar(0x2026);
}
