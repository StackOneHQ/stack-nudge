#include "hookinstaller.h"

#include "platform.h"
#include "wsl.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QSaveFile>

namespace {

struct Agent { const char *id; const char *label; const char *folder; const char *file; };
constexpr Agent agents[] = {
    {"claude-code", "Claude Code", ".claude", "settings.json"},
    {"codex", "Codex", ".codex", "hooks.json"},
    {"cursor", "Cursor", ".cursor", "hooks.json"},
    {"gemini", "Gemini", ".gemini", "settings.json"},
    {"antigravity", "Antigravity", ".gemini/antigravity-cli", "settings.json"},
    {"pi", "pi", ".pi/agent", "extensions/stack-nudge.ts"},
};

const Agent &agentFor(const QString &id)
{
    for (const Agent &agent : agents) {
        if (id == QLatin1String(agent.id))
            return agent;
    }
    return agents[0];
}

QString hookExe()
{
    return QCoreApplication::applicationDirPath() + "/stack-nudge-hook" + QLatin1String(Platform::exeSuffix);
}

QString localFile(const Agent &agent)
{
    return QDir::homePath() + u'/' + QLatin1String(agent.folder) + u'/' + QLatin1String(agent.file);
}

}

bool HookInstaller::isAnyConnected() const
{
    for (const Target &target : m_targets) {
        if (target.state == HookSetup::State::Connected)
            return true;
    }
    return false;
}

void HookInstaller::read(const QString &distro, std::function<void(const Files &, const QString &)> done)
{
    Files files;
    if (distro.isEmpty()) {
        for (const Agent &agent : agents) {
            if (!QDir(QDir::homePath() + u'/' + QLatin1String(agent.folder)).exists())
                continue;
            QFile file(localFile(agent));
            // One that's there but can't be read must not look empty.
            files.insert(agent.id, file.open(QIODevice::ReadOnly) ? file.readAll()
                                       : file.exists() ? QByteArray("unreadable") : QByteArray());
        }
        done(files, HookSetup::localProgram(hookExe()));
        return;
    }
    QByteArray script = "printf '\\036program\\n'; wslpath -u '" + QDir::toNativeSeparators(hookExe()).toUtf8().replace("'", "'\\''") + "'\n";
    for (const Agent &agent : agents) {
        const QByteArray folder = QByteArray("\"$HOME/") + agent.folder + '"';
        const QByteArray file = QByteArray("\"$HOME/") + agent.folder + '/' + agent.file + '"';
        script += "if [ -d " + folder + " ]; then printf '\\036" + agent.id + "\\n'; if [ -e " + file
            + " ]; then cat " + file + " || echo unreadable; fi; fi\n";
    }
    Wsl::run(distro, script, 5000, this, [files, done = std::move(done)](const QByteArray &output) mutable {
        QString program;
        for (const QByteArray &part : output.split('\x1e')) {
            const qsizetype end = part.indexOf('\n');
            const QString name = QString::fromUtf8(part.left(end));
            if (name == "program")
                program = QString::fromUtf8(part.mid(end + 1)).trimmed();
            else if (end > 0)
                files.insert(name, part.mid(end + 1));
        }
        done(program.isEmpty() ? Files() : files, HookSetup::wslProgram(program));
    });
}

void HookInstaller::refresh()
{
    const auto look = [this](const QString &distro) {
        ++m_looking;
        read(distro, [this, distro](const Files &files, const QString &program) {
            for (auto it = files.cbegin(); it != files.cend(); ++it) {
                const Agent &agent = agentFor(it.key());
                m_targets.insert(it.key() + u'@' + distro,
                                 {it.key(), distro,
                                  QLatin1String(agent.label) + QStringLiteral(" \u00B7 ") + (distro.isEmpty() ? Platform::thisComputer() : distro),
                                  HookSetup::state(it.value(), it.key(), program)});
            }
            --m_looking;
            emit updated();
        });
    };
    look({});
    ++m_looking;
    Wsl::runningDistros(this, [this, look](const QStringList &distros) {
        for (const QString &distro : distros)
            look(distro);
        --m_looking;
        emit updated();
    });
}

void HookInstaller::disconnectAll(std::function<void()> done)
{
    connect(this, &HookInstaller::updated, this, [this, done = std::move(done), asked = false]() mutable {
        if (isLooking())
            return;
        if (!asked) {
            asked = true;
            const QStringList ids = m_targets.keys();
            for (const QString &id : ids) {
                if (m_targets[id].state == HookSetup::State::Connected)
                    toggle(id);
            }
        }
        // Each one refreshes this list once it's written.
        if (!isAnyConnected())
            done();
    });
    refresh();
}

void HookInstaller::toggle(const QString &id)
{
    if (!m_targets.contains(id))
        return;
    const Target target = m_targets[id];
    // From the file as it is now, not as it was when the page opened.
    read(target.distro, [this, target](const Files &files, const QString &program) {
        if (!files.contains(target.agent)) {
            emit failed(tr("Couldn't reach %1.").arg(target.label));
            return;
        }
        const QByteArray file = files[target.agent];
        const bool connected = HookSetup::state(file, target.agent, program) == HookSetup::State::Connected;
        const QByteArray contents = connected ? HookSetup::disconnected(file, target.agent)
                                              : HookSetup::connected(file, target.agent, program);
        if (contents.isEmpty() && !(connected && HookSetup::isWholeFile(target.agent)))
            emit failed(tr("%1's settings aren't valid JSON, so they were left alone.").arg(target.label));
        else
            write(target, contents);
    });
}

// With no contents, removes the file. Otherwise keeps a copy of it as it was, and writes through a link rather than
// over it, for settings kept in a dotfiles folder.
void HookInstaller::write(const Target &target, const QByteArray &contents)
{
    const Agent &agent = agentFor(target.agent);
    if (target.distro.isEmpty()) {
        const QString path = localFile(agent);
        if (contents.isEmpty()) {
            if (!QFile::remove(path))
                emit failed(tr("Couldn't remove %1.").arg(QDir::toNativeSeparators(path)));
            refresh();
            return;
        }
        QDir().mkpath(QFileInfo(path).path());
        const QString backup = path + ".stack-nudge-backup";
        QFile::remove(backup);
        const bool copied = !QFile::exists(path) || QFile::copy(path, backup);
        const QFileInfo info(path);
        QSaveFile file(info.isSymLink() ? info.symLinkTarget() : path);
        if (!copied || !file.open(QIODevice::WriteOnly) || file.write(contents) != contents.size() || !file.commit())
            emit failed(tr("Couldn't write %1.").arg(QDir::toNativeSeparators(path)));
        refresh();
        return;
    }
    const QByteArray script = QByteArray("f=\"$HOME/") + agent.folder + '/' + agent.file + "\"\n"
        + (contents.isEmpty() ? QByteArray("rm -- \"$f\" && echo ok\n") : "mkdir -p \"$(dirname \"$f\")\" || exit 1\n"
        "new=$(mktemp) || exit 1\n"
        "printf %s '" + contents.toBase64() + "' | base64 -d > \"$new\" && [ -s \"$new\" ] || exit 1\n"
        "if [ -e \"$f\" ]; then cp -pL \"$f\" \"$f.stack-nudge-backup\" || exit 1; fi\n"
        "cat \"$new\" > \"$f\" && echo ok\n"
        "rm -f \"${new:?}\"\n");
    Wsl::run(target.distro, script, 5000, this, [this, target](const QByteArray &output) {
        if (output.trimmed() != "ok")
            emit failed(tr("Couldn't write the settings for %1.").arg(target.label));
        refresh();
    });
}
