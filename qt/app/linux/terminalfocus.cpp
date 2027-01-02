#include "terminalfocus.h"

#include "desktopwindows.h"
#include "processchain.h"
#include "processtable.h"
#include "tmux.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QProcess>
#include <QProcessEnvironment>
#include <QSet>

#include <optional>

namespace {

// Where an agent is to be seen.
struct Place
{
    quint32 terminal = 0;   // 0 when that can't be told
    quint32 tab = 0;
    QString project;
    std::optional<Tmux::Pane> pane;
};

template<typename Agent>
Place placeOf(const Agent &agent)
{
    if (agent.tmux.isEmpty())
        return {agent.terminalPid, agent.tabPid, agent.projectName(), {}};
    const std::optional<Tmux::Pane> pane = Tmux::find(agent.tmux, agent.tty);
    if (!pane || !pane->client)
        return {0, 0, {}, pane};
    const TerminalProcesses shown = findTerminalProcesses(pane->client->pid);
    return {shown.terminal, shown.tab, agent.projectName(), pane};
}

// An editor's terminals belong to a helper of it, and its windows to the one
// that started that.
QList<quint32> programOf(quint32 terminal, const QHash<quint32, ProcessTable::Process> &processes)
{
    QList<quint32> pids;
    while (processes.contains(terminal) && !pids.contains(terminal) && ProcessTable::isTerminal(terminal, processes[terminal])) {
        pids.append(terminal);
        terminal = processes[terminal].parent;
    }
    return pids;
}

DesktopWindows::Wanted windowOf(const Place &place, const QHash<quint32, ProcessTable::Process> &processes)
{
    return {programOf(place.terminal, processes), ProcessTable::variable(place.tab, "WINDOWID").toULongLong(), place.project};
}

QDBusMessage ask(const QString &service, const QString &path, const QString &interface, const QString &method, const QVariantList &arguments = {})
{
    QDBusMessage message = QDBusMessage::createMethodCall(service, path, interface, method);
    message.setArguments(arguments);
    message.setAutoStartService(false);
    return QDBusConnection::sessionBus().call(message, QDBus::Block, 1000);
}

struct KonsoleTab
{
    QString service;
    QString window;
    int session = 0;

    explicit KonsoleTab(quint32 tab)
        : service(ProcessTable::variable(tab, "KONSOLE_DBUS_SERVICE"))
        , window(ProcessTable::variable(tab, "KONSOLE_DBUS_WINDOW"))
        , session(ProcessTable::variable(tab, "KONSOLE_DBUS_SESSION").section(u'/', -1).toInt())
    {
    }
    bool isKnown() const { return !service.isEmpty() && !window.isEmpty() && session > 0; }
    QDBusMessage call(const QString &method, const QVariantList &arguments = {}) const
    {
        return ask(service, window, QStringLiteral("org.kde.konsole.Window"), method, arguments);
    }
};

enum class Shown { No, Tab, TabAndWindow };

// A program in a terminal can have been started by another one, and have its
// variables too, so they only count in the terminal they're from.
Shown showTab(const Place &place, const QString &terminal)
{
    const auto variable = [&place](const char *name) { return ProcessTable::variable(place.tab, name); };
    if (terminal.startsWith("konsole") || terminal.startsWith("yakuake")) {
        const KonsoleTab tab(place.tab);
        return tab.isKnown() && tab.call("setCurrentSession", {tab.session}).type() == QDBusMessage::ReplyMessage ? Shown::Tab : Shown::No;
    }
    if (terminal.startsWith("gnome-terminal")) {
        // It has no call for this either, but its search results open tabs.
        const QString screen = variable("GNOME_TERMINAL_SCREEN").section(u'/', -1).replace(u'_', u'-');
        const QString service = variable("GNOME_TERMINAL_SERVICE");
        if (screen.isEmpty() || service.isEmpty())
            return Shown::No;
        const QDBusMessage reply = ask(service, "/org/gnome/Terminal/SearchProvider", "org.gnome.Shell.SearchProvider2", "ActivateResult",
                                       {screen, QStringList(), 0u});
        return reply.type() == QDBusMessage::ReplyMessage ? Shown::TabAndWindow : Shown::No;
    }
    if (terminal.startsWith("kitty")) {
        // Only there if you've let kitty be controlled.
        const QString socket = variable("KITTY_LISTEN_ON");
        const QString window = variable("KITTY_WINDOW_ID");
        if (!socket.isEmpty() && !window.isEmpty()
            && QProcess::startDetached("kitty", {"@", "--to", socket, "focus-window", "--match", "id:" + window}))
            return Shown::Tab;
    }
    if (terminal.startsWith("wezterm")) {
        const QString pane = variable("WEZTERM_PANE");
        QProcess wezterm;
        QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
        environment.insert("WEZTERM_UNIX_SOCKET", variable("WEZTERM_UNIX_SOCKET"));
        wezterm.setProcessEnvironment(environment);
        wezterm.setProgram("wezterm");
        wezterm.setArguments({"cli", "activate-pane", "--pane-id", pane});
        if (!pane.isEmpty() && wezterm.startDetached())
            return Shown::Tab;
    }
    return Shown::No;
}

template<typename Agent>
bool focusAgent(const Agent &agent)
{
    const Place place = placeOf(agent);
    if (place.pane)
        Tmux::show(agent.tmux, *place.pane);
    if (!place.terminal)
        return false;
    const auto processes = ProcessTable::all();
    const DesktopWindows::Wanted window = windowOf(place, processes);
    // It knows which of its windows has the tab, and we'd have to guess.
    if (showTab(place, processes.value(place.terminal).name) == Shown::TabAndWindow && DesktopWindows::canRaiseThemselves())
        return true;
    return DesktopWindows::show(window);
}

// Whether it's the tab you see, if its window is the one in front.
bool isTabInFront(const Place &place, const QHash<quint32, ProcessTable::Process> &processes)
{
    if (const KonsoleTab tab(place.tab); processes[place.terminal].name == "konsole" && tab.isKnown())
        return tab.call("currentSession").arguments().value(0).toInt() == tab.session;
    // Most don't say. With only one there's no doubt.
    QSet<QString> tabs;
    for (const ProcessTable::Process &process : processes) {
        if (process.parent == place.terminal && !process.tty.isEmpty())
            tabs.insert(process.tty);
    }
    return tabs.size() == 1;
}

}

bool TerminalFocus::focus(const NudgeEvent &event)
{
    return focusAgent(event);
}

void TerminalFocus::focus(const AgentSession &session, QObject *, std::function<void(bool)> done)
{
    done(focusAgent(session));
}

bool TerminalFocus::isFocused(const NudgeEvent &event)
{
    const Place place = placeOf(event);
    if (!place.terminal || (place.pane && !place.pane->isShowing))
        return false;
    const std::optional<DesktopWindows::Window> front = DesktopWindows::inFront();
    const auto processes = ProcessTable::all();
    const DesktopWindows::Wanted window = windowOf(place, processes);
    return front && window.pids.contains(front->pid) && (!window.id || window.id == front->id || DesktopWindows::count(window) == 1)
        && isTabInFront(place, processes);
}
