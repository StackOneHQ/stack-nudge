#include "hooksetup.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>

#include <optional>

namespace {

struct Hook { const char *event; const char *argument; int timeout; };
constexpr Hook hooks[] = {{"Stop", "stop", 30}, {"PermissionRequest", "permission", 600}};

QString command(const QString &program, const QString &agent, const Hook &hook)
{
    return program + u' ' + agent + u' ' + QLatin1String(hook.argument);
}

// Only a plain run of our program: a wrapper or a redirect around it is the
// user's own.
bool isOurs(const QString &command, const QString &agent)
{
    static const QRegularExpression pattern(
        "^(?:WSLENV=\"[^\"]*\" )?(['\"]?)[^'\"|;&<>]*stack-nudge-hook\\.exe\\1 (\\S+) [a-z]+$");
    return pattern.match(command).captured(2) == agent;
}

// nullopt when the file isn't JSON we understand. No file, or an empty one, is
// an empty object.
std::optional<QJsonObject> read(const QByteArray &file)
{
    if (file.trimmed().isEmpty())
        return QJsonObject();
    const QJsonDocument document = QJsonDocument::fromJson(file);
    if (!document.isObject())
        return std::nullopt;
    const QJsonValue all = document["hooks"];
    if (!all.isUndefined() && !all.isObject())
        return std::nullopt;
    for (const Hook &hook : hooks) {
        const QJsonValue entries = all[QLatin1String(hook.event)];
        if (entries.isUndefined())
            continue;
        if (!entries.isArray())
            return std::nullopt;
        const QJsonArray list = entries.toArray();
        for (const QJsonValue &entry : list) {
            if (!entry.isObject())
                return std::nullopt;
        }
    }
    return document.object();
}

QJsonArray without(const QJsonArray &entries, const QString &agent)
{
    QJsonArray kept;
    for (const QJsonValue &value : entries) {
        QJsonObject entry = value.toObject();
        const QJsonArray commands = entry["hooks"].toArray();
        QJsonArray others;
        for (const QJsonValue &one : commands) {
            if (!isOurs(one["command"].toString(), agent))
                others.append(one);
        }
        if (others.size() == commands.size()) {
            kept.append(value);
        } else if (!others.isEmpty()) {
            entry.insert("hooks", others);
            kept.append(entry);
        }
    }
    return kept;
}

QByteArray edited(const QByteArray &file, const QString &agent, const QString &program)
{
    auto root = read(file);
    if (!root)
        return {};
    QJsonObject all = (*root)["hooks"].toObject();
    for (const Hook &hook : hooks) {
        QJsonArray entries = without(all[QLatin1String(hook.event)].toArray(), agent);
        if (!program.isEmpty()) {
            entries.append(QJsonObject{
                {"matcher", ""},
                {"hooks", QJsonArray{QJsonObject{{"type", "command"}, {"timeout", hook.timeout},
                                                 {"command", command(program, agent, hook)}}}}});
        }
        if (entries.isEmpty())
            all.remove(QLatin1String(hook.event));
        else
            all.insert(QLatin1String(hook.event), entries);
    }
    if (all.isEmpty())
        root->remove("hooks");
    else
        root->insert("hooks", all);
    return QJsonDocument(*root).toJson();
}

}

HookSetup::State HookSetup::state(const QByteArray &file, const QString &agent, const QString &program)
{
    const auto root = read(file);
    if (!root)
        return State::Unreadable;
    int ours = 0;
    int current = 0;
    for (const Hook &hook : hooks) {
        const QJsonArray entries = (*root)["hooks"][QLatin1String(hook.event)].toArray();
        for (const QJsonValue &entry : entries) {
            const QJsonArray commands = entry["hooks"].toArray();
            for (const QJsonValue &one : commands) {
                const QString text = one["command"].toString();
                ours += isOurs(text, agent);
                current += text == command(program, agent, hook);
            }
        }
    }
    return ours == 0 ? State::Missing : ours == 2 && current == 2 ? State::Connected : State::Outdated;
}

QByteArray HookSetup::connected(const QByteArray &file, const QString &agent, const QString &program)
{
    return edited(file, agent, program);
}

QByteArray HookSetup::disconnected(const QByteArray &file, const QString &agent)
{
    return edited(file, agent, {});
}

// Forward slashes: agents on Windows run hooks through Git Bash when it's there.
QString HookSetup::windowsProgram(const QString &exe)
{
    QString path = exe;
    path.replace(u'\\', u'/');
    return path.contains(u' ') ? u'"' + path + u'"' : path;
}

// WSLENV carries these two variables into a Windows program.
QString HookSetup::wslProgram(const QString &exe)
{
    return "WSLENV=\"$WSLENV:WSL_DISTRO_NAME:CLAUDE_CODE_ENTRYPOINT\" "
        + (exe.contains(u' ') || exe.contains(u'(') ? u'\'' + exe + u'\'' : exe);
}
