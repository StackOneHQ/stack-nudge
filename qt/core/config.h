#pragma once

#include <QHash>
#include <QString>

// Where StackNudge keeps its files: ~/.stack-nudge, or STACKNUDGE_HOME, for
// tests.
QString stackNudgeDir();

// ~/.stack-nudge/config, the same KEY=value file the macOS app keeps.
class Config
{
public:
    static Config load(const QString &path = defaultPath());
    static Config parse(const QString &text);
    static QString defaultPath();

    QString text(const QString &key, const QString &fallback = {}) const;
    bool flag(const QString &key, bool fallback) const;
    // The option nearest to what the file says, so a hand-edited value still
    // lands on one Settings can show.
    int choice(const QString &key, const QList<int> &options, int fallback) const;

    // Updates the file as well. Every other line stays as it was.
    bool set(const QString &key, const QString &value);

private:
    static QString withValue(const QString &text, const QString &key, const QString &value);

    QString m_path;
    QHash<QString, QString> m_values;
};
