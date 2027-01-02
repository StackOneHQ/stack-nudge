#pragma once

#include <QList>
#include <QString>

// What's said aloud: the phrases in phrases/<lang>.sh, less the ones turned
// off, plus the ones you've added. Those changes are in phrases.user.json, in
// the macOS app's format.
class PhraseBook
{
public:
    struct Entry
    {
        bool permission = false;    // for a prompt, rather than a finished turn
        QString phrase;
        bool isOwn = false;
        bool isOff = false;
    };

    explicit PhraseBook(const QString &path) : m_path(path) {}

    void load(const QString &language, const QString &script);
    const QList<Entry> &entries() const { return m_entries; }
    // One at random, or nothing when they're all off.
    QString choose(bool permission) const;
    // False when it's empty or there already.
    bool add(bool permission, const QString &phrase);
    void toggle(int index);
    void remove(int index);

    // The strings in a shell array, read as text: the script is never run.
    static QStringList parseArray(const QString &name, const QString &script);
    // A project's name as it's said: "my-api" is "my A P I".
    static QString spokenName(const QString &name);
    static QString fill(QString phrase, const QString &name) { return phrase.replace("%s", name); }

private:
    void save() const;

    QString m_path;
    QString m_language;
    QList<Entry> m_entries;
};
