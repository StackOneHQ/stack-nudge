#include "tmux.h"

#include <QHash>
#include <QProcess>
#include <QStandardPaths>

namespace {

QByteArray run(const QString &socket, const QStringList &arguments)
{
    QString program = QStandardPaths::findExecutable("tmux");
    if (program.isEmpty())
        program = QStandardPaths::findExecutable("tmux", {"/opt/homebrew/bin", "/usr/local/bin"});
    if (program.isEmpty())
        return {};
    QProcess tmux;
    tmux.setStandardErrorFile(QProcess::nullDevice());
    tmux.start(program, QStringList{"-S", socket} + arguments);
    if (!tmux.waitForFinished(1000)) {
        tmux.kill();
        tmux.waitForFinished(200);
        return {};
    }
    return tmux.readAllStandardOutput();
}

}

std::optional<Tmux::Pane> Tmux::find(const QString &socket, const QString &tty)
{
    if (tty.isEmpty())
        return {};
    const QByteArray listing = run(socket, {"list-panes", "-a", "-F", "P #{pane_tty} #{pane_id} #{session_id} #{window_id} #{window_active}#{pane_active}", ";",
                                            "list-clients", "-F", "C #{client_tty} #{client_pid} #{session_id} #{client_control_mode} #{client_activity}"});
    std::optional<Pane> pane;
    // Sessions can share a window, each with a current one of its own.
    QHash<QByteArray, bool> isCurrentIn;
    QByteArray session;
    QByteArray window;
    qint64 latest = -1;
    for (const QByteArray &line : listing.split('\n')) {
        const QList<QByteArray> fields = line.split(' ');
        if (fields.size() == 6 && fields[0] == "P" && QString::fromUtf8(fields[1]) == tty) {
            if (!pane) {
                pane = Pane{QString::fromUtf8(fields[2]), {}, false, {}};
                session = fields[3];
                window = fields[4];
            }
            isCurrentIn[fields[3]] |= fields[5] == "11";
        } else if (fields.size() == 6 && fields[0] == "C" && pane) {
            const Client client{fields[2].toUInt(), QString::fromUtf8(fields[1]), fields[4] == "1", !isCurrentIn.contains(fields[3])};
            // One that draws its panes itself can't be turned to another session.
            if (client.isElsewhere && client.isControl)
                continue;
            const qint64 used = fields[5].toLongLong();
            const bool isNearer = pane->client && pane->client->isElsewhere && !client.isElsewhere;
            const bool isFurther = pane->client && !pane->client->isElsewhere && client.isElsewhere;
            if (isNearer || (!isFurther && used > latest)) {
                pane->client = client;
                latest = used;
                if (!client.isElsewhere)
                    session = fields[3];
            }
        }
    }
    if (pane) {
        pane->window = QString::fromUtf8(session + ':' + window);
        pane->isShowing = pane->client && !pane->client->isElsewhere && isCurrentIn.value(session);
    }
    return pane;
}

void Tmux::show(const QString &socket, const Pane &pane)
{
    QStringList arguments{"select-window", "-t", pane.window, ";", "select-pane", "-t", pane.id};
    if (pane.client && pane.client->isElsewhere)
        arguments << ";" << "switch-client" << "-c" << pane.client->tty << "-t" << pane.window;
    run(socket, arguments);
}
