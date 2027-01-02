#pragma once

#include <QByteArray>
#include <QString>

#include <optional>

// An agent in tmux belongs to tmux's server, which no terminal started. So tmux
// is asked where its pane is being shown.
namespace Tmux {

// Something attached to the server, in a terminal.
struct Client
{
    quint32 pid = 0;
    QString tty;
    bool isControl = false;     // `tmux -CC`: the terminal draws the panes itself
    bool isElsewhere = false;   // showing another session
};

struct Pane
{
    QString id;                 // "%4"
    QString window;             // "$1:@3", in the session its client is showing
    bool isShowing = false;
    std::optional<Client> client;   // the one last used
};

// By the pane's own tty, which no other pane has in any server. Waits for tmux's
// answer, which takes a few ms.
std::optional<Pane> find(const QString &socket, const QString &tty);

// Turns its client to that pane.
void show(const QString &socket, const Pane &pane);

}
