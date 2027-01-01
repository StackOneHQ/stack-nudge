#include "terminalfocus.h"

#include "wsl.h"

#include <QElapsedTimer>
#include <QStringList>
#include <QThread>
#include <QTimer>

#include <windows.h>
#include <uiautomation.h>

#include <memory>
#include <vector>

namespace {

QString windowText(HWND window)
{
    wchar_t text[1024];
    return QString::fromWCharArray(text, GetWindowTextW(window, text, 1024));
}

// Our stay on another process's console. Every console program gets its own
// from the terminal, so the tab's title and window can be read from there.
class TabConsole
{
public:
    explicit TabConsole(DWORD pid)
    {
        // A Ctrl+C typed in the tab while we're attached would end us too.
        SetConsoleCtrlHandler(nullptr, TRUE);
        m_attached = pid && AttachConsole(pid);
    }
    ~TabConsole()
    {
        if (m_attached)
            FreeConsole();
    }
    TabConsole(const TabConsole &) = delete;
    TabConsole &operator=(const TabConsole &) = delete;

    explicit operator bool() const { return m_attached; }

    QString title() const
    {
        wchar_t text[1024];
        return QString::fromWCharArray(text, int(GetConsoleTitleW(text, 1024)));
    }

    void setTitle(const QString &title) { SetConsoleTitleW(reinterpret_cast<const wchar_t *>(title.utf16())); }

    // The terminal window showing the tab. Windows Terminal owns the hidden
    // pseudo-console window; a classic console is its own window.
    HWND window() const
    {
        const HWND console = GetConsoleWindow();
        const HWND root = console ? GetAncestor(console, GA_ROOTOWNER) : nullptr;
        return root && IsWindowVisible(root) ? root : nullptr;
    }

private:
    bool m_attached = false;
};

struct WindowSearch
{
    DWORD pid;
    QString project;
    HWND first = nullptr;
    HWND matching = nullptr;
};

BOOL CALLBACK visitWindow(HWND window, LPARAM param)
{
    auto *search = reinterpret_cast<WindowSearch *>(param);
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    if (pid != search->pid || !IsWindowVisible(window) || GetWindow(window, GW_OWNER))
        return TRUE;
    const QString title = windowText(window);
    if (title.isEmpty())
        return TRUE;
    if (!search->first)
        search->first = window;
    if (!search->project.isEmpty() && title.contains(search->project, Qt::CaseInsensitive)) {
        search->matching = window;
        return FALSE;
    }
    return TRUE;
}

// For editors, whose integrated terminals don't lead back to a window: the one
// named after the project, else any.
HWND windowOfProcess(DWORD pid, const QString &project)
{
    WindowSearch search{pid, project};
    if (pid)
        EnumWindows(visitWindow, reinterpret_cast<LPARAM>(&search));
    return search.matching ? search.matching : search.first;
}

template <typename T>
class Com
{
public:
    Com() = default;
    ~Com() { if (m_ptr) m_ptr->Release(); }
    Com(const Com &) = delete;
    Com &operator=(const Com &) = delete;
    T **out() { return &m_ptr; }
    T *operator->() const { return m_ptr; }
    T *get() const { return m_ptr; }
    explicit operator bool() const { return m_ptr; }

private:
    T *m_ptr = nullptr;
};

class TabStrip
{
public:
    explicit TabStrip(HWND window)
    {
        Com<IUIAutomation> automation;
        if (FAILED(CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER,
                                    __uuidof(IUIAutomation), reinterpret_cast<void **>(automation.out()))))
            return;
        Com<IUIAutomationElement> root;
        if (FAILED(automation->ElementFromHandle(window, root.out())) || !root)
            return;
        VARIANT type;
        VariantInit(&type);
        type.vt = VT_I4;
        type.lVal = UIA_TabItemControlTypeId;
        Com<IUIAutomationCondition> isTab;
        if (SUCCEEDED(automation->CreatePropertyCondition(UIA_ControlTypePropertyId, type, isTab.out())))
            root->FindAll(TreeScope_Descendants, isTab.get(), m_tabs.out());
    }

    QStringList names() const
    {
        QStringList all;
        int count = 0;
        if (!m_tabs || FAILED(m_tabs->get_Length(&count)))
            return all;
        for (int i = 0; i < count; ++i) {
            Com<IUIAutomationElement> tab;
            BSTR name = nullptr;
            if (SUCCEEDED(m_tabs->GetElement(i, tab.out())) && SUCCEEDED(tab->get_CurrentName(&name)))
                all.append(QString::fromWCharArray(name, int(SysStringLen(name))));
            else
                all.append(QString());
            SysFreeString(name);
        }
        return all;
    }

    std::vector<int> named(const QString &title) const
    {
        std::vector<int> found;
        const QStringList all = names();
        for (int i = 0; i < all.size(); ++i) {
            if (all[i] == title)
                found.push_back(i);
        }
        return found;
    }

    bool select(int index) const
    {
        Com<IUIAutomationElement> tab;
        Com<IUIAutomationSelectionItemPattern> item;
        return SUCCEEDED(m_tabs->GetElement(index, tab.out()))
            && SUCCEEDED(tab->GetCurrentPatternAs(UIA_SelectionItemPatternId,
                                                  __uuidof(IUIAutomationSelectionItemPattern),
                                                  reinterpret_cast<void **>(item.out())))
            && item && SUCCEEDED(item->Select());
    }

private:
    Com<IUIAutomationElementArray> m_tabs;
};

// Tabs are matched by title, which is the only thing a tab and its process
// share. Titles repeat ("Claude Code" twice) and change under us (the spinner),
// so when one doesn't settle it the tab is briefly given a unique one.
void selectTab(HWND window, TabConsole &console)
{
    const QString title = console.title();
    const TabStrip tabs(window);
    const std::vector<int> matches = tabs.named(title);
    if (matches.size() == 1) {
        tabs.select(matches.front());
        return;
    }
    const QString marker = QStringLiteral("stack-nudge %1").arg(GetTickCount64());
    console.setTitle(marker);
    for (int attempt = 0; attempt < 10; ++attempt) {
        QThread::msleep(20);
        const TabStrip marked(window);
        const std::vector<int> found = marked.named(marker);
        if (!found.empty()) {
            marked.select(found.front());
            break;
        }
    }
    // Unless the agent has already set its own again.
    if (console.title() == marker)
        console.setTitle(title);
}

bool raise(HWND window)
{
    if (IsIconic(window))
        ShowWindow(window, SW_RESTORE);
    return SetForegroundWindow(window);
}

BOOL CALLBACK collectTerminals(HWND window, LPARAM param)
{
    wchar_t name[64];
    GetClassNameW(window, name, 64);
    if (IsWindowVisible(window) && QString::fromWCharArray(name) == QLatin1String("CASCADIA_HOSTING_WINDOW_CLASS"))
        reinterpret_cast<std::vector<HWND> *>(param)->push_back(window);
    return TRUE;
}

std::vector<HWND> terminalWindows()
{
    std::vector<HWND> windows;
    EnumWindows(collectTerminals, reinterpret_cast<LPARAM>(&windows));
    return windows;
}

struct EditorSearch
{
    QString project;
    HWND found = nullptr;
};

BOOL CALLBACK visitEditor(HWND window, LPARAM param)
{
    auto *search = reinterpret_cast<EditorSearch *>(param);
    const QString title = IsWindowVisible(window) ? windowText(window) : QString();
    const bool editor = title.endsWith("Visual Studio Code") || title.endsWith("Cursor") || title.endsWith("Zed");
    if (!editor || !title.contains(search->project, Qt::CaseInsensitive))
        return TRUE;
    search->found = window;
    return FALSE;
}

// The editor window with a project open, for a terminal inside one.
HWND editorWindow(const QString &project)
{
    EditorSearch search{project};
    if (!project.isEmpty())
        EnumWindows(visitEditor, reinterpret_cast<LPARAM>(&search));
    return search.found;
}

// Windows can't see which tab a WSL tty belongs to. But whatever is written to
// the tty reaches its tab, so write a title nothing else has, look for it, and
// put the old one back.
class TtySearch : public QObject
{
public:
    TtySearch(const AgentSession &session, QObject *parent, std::function<void(bool)> done)
        : QObject(parent), m_marker(QStringLiteral("stack-nudge %1").arg(GetTickCount64())), m_project(session.projectName()), m_done(std::move(done))
    {
        for (HWND window : terminalWindows())
            m_before.push_back({window, TabStrip(window).names()});

        // Written over and over, since a working agent keeps setting its own.
        // The title to put back arrives on stdin. Each is an OSC 0 sequence.
        const QString script = QStringLiteral(
            "tty='%1'; [ -w \"$tty\" ] || exit 0\n"
            "(i=0; while [ $i -lt 60 ]; do printf '\\033]0;%2\\007' > \"$tty\"; sleep 0.05; i=$((i+1)); done) &\n"
            "writer=$!\n"
            "IFS= read -r title\n"
            "kill $writer 2>/dev/null; wait $writer 2>/dev/null\n"
            "printf '\\033]0;%s\\007' \"$title\" > \"$tty\"\n").arg(session.tty, m_marker);
        m_process = Wsl::command(session.distro, script, this);
        m_process->start();
        m_clock.start();
        connect(&m_poll, &QTimer::timeout, this, &TtySearch::look);
        m_poll.start(40);
    }

private:
    void look()
    {
        for (const auto &[window, names] : m_before) {
            const TabStrip tabs(window);
            const std::vector<int> found = tabs.named(m_marker);
            if (found.empty())
                continue;
            const int index = found.front();
            raise(window);
            tabs.select(index);
            finish(true, names.value(index));
            return;
        }
        if (m_clock.elapsed() > 2500) {
            const HWND editor = editorWindow(m_project);
            finish(editor && raise(editor), {});
        }
    }

    void finish(bool found, const QString &title)
    {
        m_poll.stop();
        // Titles can't hold a control character, so neither can this line.
        m_process->write(title.toUtf8() + '\n');
        m_process->closeWriteChannel();
        QTimer::singleShot(5000, this, &QObject::deleteLater);
        m_done(found);
    }

    struct Window { HWND handle; QStringList names; };
    std::vector<Window> m_before;
    QString m_marker;
    QString m_project;
    QProcess *m_process = nullptr;
    QTimer m_poll;
    QElapsedTimer m_clock;
    std::function<void(bool)> m_done;
};

}

void TerminalFocus::focus(const AgentSession &session, QObject *context, std::function<void(bool)> done)
{
    if (!session.distro.isEmpty()) {
        new TtySearch(session, context, std::move(done));
        return;
    }
    NudgeEvent event;
    event.projectPath = session.path;
    event.terminalPid = session.terminalPid;
    event.tabPid = session.tabPid;
    done(focus(event));
}

bool TerminalFocus::focus(const NudgeEvent &event)
{
    TabConsole console(event.tabPid);
    HWND window = console ? console.window() : nullptr;
    const bool hasTabs = window && window != GetConsoleWindow();
    if (!window)
        window = windowOfProcess(event.terminalPid, event.projectName());
    if (!window)
        return false;
    // Raise first: the right to take the foreground came with the key press
    // and doesn't last through a slow tab search.
    const bool raised = raise(window);
    if (hasTabs)
        selectTab(window, console);
    return raised;
}

bool TerminalFocus::isFocused(const NudgeEvent &event)
{
    const HWND foreground = GetForegroundWindow();
    if (!foreground)
        return false;
    const TabConsole console(event.tabPid);
    if (!console || console.window() != foreground)
        return false;
    // Windows Terminal titles its window after the tab in front.
    return foreground == GetConsoleWindow() || windowText(foreground) == console.title();
}
