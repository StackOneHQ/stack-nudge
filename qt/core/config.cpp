#include "config.h"

#include <QDir>
#include <QFile>
#include <QSaveFile>

#include <algorithm>

namespace {

// The key a line sets, or empty for a comment or anything else.
QString keyOf(const QString &line)
{
    const QString trimmed = line.trimmed();
    const qsizetype equals = trimmed.indexOf(u'=');
    return equals > 0 && !trimmed.startsWith(u'#') ? trimmed.left(equals).trimmed() : QString();
}

QString unquoted(const QString &value)
{
    if (value.size() >= 2 && value.front() == value.back() && (value.front() == u'"' || value.front() == u'\''))
        return value.mid(1, value.size() - 2);
    return value;
}

}

QString stackNudgeDir()
{
    const QString custom = qEnvironmentVariable("STACKNUDGE_HOME");
    return custom.isEmpty() ? QDir::homePath() + "/.stack-nudge" : QDir::fromNativeSeparators(custom);
}

QString Config::defaultPath()
{
    return stackNudgeDir() + "/config";
}

Config Config::load(const QString &path)
{
    QFile file(path);
    Config config = file.open(QIODevice::ReadOnly) ? parse(QString::fromUtf8(file.readAll())) : Config();
    config.m_path = path;
    return config;
}

Config Config::parse(const QString &text)
{
    Config config;
    for (const QString &line : text.split(u'\n')) {
        const QString key = keyOf(line);
        if (!key.isEmpty())
            config.m_values.insert(key, unquoted(line.mid(line.indexOf(u'=') + 1).trimmed()));
    }
    return config;
}

QString Config::text(const QString &key, const QString &fallback) const
{
    const QString value = m_values.value(key);
    return value.isEmpty() ? fallback : value;
}

bool Config::flag(const QString &key, bool fallback) const
{
    const QString value = m_values.value(key).toLower();
    return value == "true" ? true : value == "false" ? false : fallback;
}

int Config::choice(const QString &key, const QList<int> &options, int fallback) const
{
    bool ok = false;
    const int value = m_values.value(key).toInt(&ok);
    if (!ok)
        return fallback;
    return *std::min_element(options.cbegin(), options.cend(),
                             [value](int a, int b) { return std::abs(a - value) < std::abs(b - value); });
}

QString Config::withValue(const QString &text, const QString &key, const QString &value)
{
    QStringList lines = text.split(u'\n');
    while (!lines.isEmpty() && lines.last().trimmed().isEmpty())
        lines.removeLast();
    const QString line = key + u'=' + value;
    bool found = false;
    for (QString &existing : lines) {
        if (keyOf(existing) == key) {
            existing = line;
            found = true;
        }
    }
    if (!found)
        lines.append(line);
    return lines.join(u'\n') + u'\n';
}

bool Config::set(const QString &key, const QString &value)
{
    m_values.insert(key, value);
    if (m_path.isEmpty())
        return true;
    // Read again rather than kept: the file may have been edited since.
    QString text;
    QFile existing(m_path);
    if (existing.exists()) {
        if (!existing.open(QIODevice::ReadOnly))
            return false;
        text = QString::fromUtf8(existing.readAll());
        existing.close();
    }
    QDir().mkpath(QFileInfo(m_path).path());
    QSaveFile file(m_path);
    return file.open(QIODevice::WriteOnly) && file.write(withValue(text, key, value).toUtf8()) >= 0 && file.commit();
}
