#include "phrases.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSaveFile>

#include <algorithm>

namespace {

QJsonObject readUserFile(const QString &path)
{
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject();
}

QString poolName(bool permission)
{
    return permission ? "notification" : "response";
}

}

QStringList PhraseBook::parseArray(const QString &name, const QString &script)
{
    const QString opener = name + "=(";
    const qsizetype start = script.indexOf(opener);
    QStringList items;
    if (start < 0)
        return items;
    QString current;
    bool quoted = false, escaped = false;
    for (qsizetype i = start + opener.size(); i < script.size(); ++i) {
        const QChar c = script[i];
        if (!quoted) {
            if (c == u')')
                break;
            quoted = c == u'"';
        } else if (escaped) {
            current += c;
            escaped = false;
        } else if (c == u'\\') {
            escaped = true;
        } else if (c == u'"') {
            items.append(std::exchange(current, {}));
            quoted = false;
        } else {
            current += c;
        }
    }
    return items;
}

QString PhraseBook::spokenName(const QString &name)
{
    static const QRegularExpression separators("[-_\\s]+");
    static const QStringList acronyms{"mcp", "api", "cli", "hris", "ai"};
    QStringList words = name.split(separators, Qt::SkipEmptyParts);
    for (QString &word : words) {
        if (word.compare("stackone", Qt::CaseInsensitive) == 0)
            word = "stack one";
        else if (acronyms.contains(word.toLower()))
            word = word.toUpper().split(QString(), Qt::SkipEmptyParts).join(u' ');
    }
    return words.join(u' ');
}

void PhraseBook::load(const QString &language, const QString &script)
{
    m_language = language;
    m_entries.clear();
    const QJsonObject changes = readUserFile(m_path)[language].toObject();
    for (const bool permission : {false, true}) {
        const QJsonObject pool = changes[poolName(permission)].toObject();
        const QJsonArray off = pool["disabled"].toArray();
        for (const QString &phrase : parseArray(permission ? "TEMPLATES_NOTIFICATION" : "TEMPLATES_RESPONSE", script))
            m_entries.append({permission, phrase, false, off.contains(phrase)});
        for (const QJsonValue &phrase : pool["custom"].toArray()) {
            if (!phrase.toString().isEmpty())
                m_entries.append({permission, phrase.toString(), true, false});
        }
    }
}

QString PhraseBook::choose(bool permission) const
{
    QStringList candidates;
    for (const Entry &entry : m_entries) {
        if (entry.permission == permission && !entry.isOff)
            candidates.append(entry.phrase);
    }
    return candidates.isEmpty() ? QString() : candidates[QRandomGenerator::global()->bounded(candidates.size())];
}

bool PhraseBook::add(bool permission, const QString &phrase)
{
    const QString trimmed = phrase.trimmed();
    const bool known = std::any_of(m_entries.cbegin(), m_entries.cend(), [&](const Entry &entry) {
        return entry.permission == permission && entry.phrase == trimmed;
    });
    if (trimmed.isEmpty() || known)
        return false;
    // Prompts come after finished turns, so the end of each run.
    const auto end = permission ? m_entries.end()
        : std::find_if(m_entries.begin(), m_entries.end(), [](const Entry &entry) { return entry.permission; });
    m_entries.insert(end, {permission, trimmed, true, false});
    save();
    return true;
}

void PhraseBook::toggle(int index)
{
    if (index < 0 || index >= m_entries.size() || m_entries[index].isOwn)
        return;
    m_entries[index].isOff = !m_entries[index].isOff;
    save();
}

void PhraseBook::remove(int index)
{
    if (index < 0 || index >= m_entries.size() || !m_entries[index].isOwn)
        return;
    m_entries.removeAt(index);
    save();
}

void PhraseBook::save() const
{
    QJsonObject language;
    for (const bool permission : {false, true}) {
        QJsonArray custom, disabled;
        for (const Entry &entry : m_entries) {
            if (entry.permission == permission && entry.isOwn)
                custom.append(entry.phrase);
            else if (entry.permission == permission && entry.isOff)
                disabled.append(entry.phrase);
        }
        QJsonObject pool;
        if (!custom.isEmpty())
            pool.insert("custom", custom);
        if (!disabled.isEmpty())
            pool.insert("disabled", disabled);
        if (!pool.isEmpty())
            language.insert(poolName(permission), pool);
    }
    // The other languages stay as they are.
    QJsonObject all = readUserFile(m_path);
    if (language.isEmpty())
        all.remove(m_language);
    else
        all.insert(m_language, language);
    QDir().mkpath(QFileInfo(m_path).path());
    QSaveFile file(m_path);
    if (file.open(QIODevice::WriteOnly) && file.write(QJsonDocument(all).toJson()) >= 0)
        file.commit();
}
