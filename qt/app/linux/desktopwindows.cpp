#include "desktopwindows.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTemporaryFile>

#include <algorithm>
#include <cstdlib>
#include <memory>

#include <xcb/xcb.h>

using namespace DesktopWindows;

namespace {

template<typename T>
using Reply = std::unique_ptr<T, decltype(&std::free)>;

// A connection of our own, as Qt's may be to Wayland.
class XDesktop
{
public:
    XDesktop() : m_connection(xcb_connect(nullptr, &m_screenNumber))
    {
        if (xcb_connection_has_error(m_connection))
            return;
        xcb_screen_iterator_t screens = xcb_setup_roots_iterator(xcb_get_setup(m_connection));
        for (int i = 0; i < m_screenNumber && screens.rem; ++i)
            xcb_screen_next(&screens);
        m_root = screens.rem ? screens.data->root : XCB_NONE;
    }
    ~XDesktop() { xcb_disconnect(m_connection); }
    Q_DISABLE_COPY_MOVE(XDesktop)

    QList<Window> windows() const
    {
        QList<Window> windows;
        const QByteArray ids = property(m_root, "_NET_CLIENT_LIST");
        for (qsizetype i = 0; i + 4 <= ids.size(); i += 4)
            windows.append(window(number(ids.mid(i, 4))));
        return windows;
    }

    std::optional<Window> active() const
    {
        const xcb_window_t id = number(property(m_root, "_NET_ACTIVE_WINDOW"));
        return id ? std::optional(window(id)) : std::nullopt;
    }

    void activate(xcb_window_t id) const
    {
        xcb_client_message_event_t event{};
        event.response_type = XCB_CLIENT_MESSAGE;
        event.format = 32;
        event.window = id;
        event.type = atom("_NET_ACTIVE_WINDOW");
        // From a tool you're using, which window managers don't hold back.
        event.data.data32[0] = 2;
        xcb_send_event(m_connection, false, m_root, XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY | XCB_EVENT_MASK_SUBSTRUCTURE_REDIRECT,
                       reinterpret_cast<const char *>(&event));
        // Waits for an answer to something, so that it has been sent by now.
        atom("_NET_ACTIVE_WINDOW");
    }

private:
    xcb_atom_t atom(const QByteArray &name) const
    {
        const Reply<xcb_intern_atom_reply_t> reply(
            xcb_intern_atom_reply(m_connection, xcb_intern_atom(m_connection, false, uint16_t(name.size()), name.constData()), nullptr), &std::free);
        return reply ? reply->atom : xcb_atom_t(XCB_ATOM_NONE);
    }

    QByteArray property(xcb_window_t id, const QByteArray &name) const
    {
        if (!m_root)
            return {};
        const Reply<xcb_get_property_reply_t> reply(
            xcb_get_property_reply(m_connection, xcb_get_property(m_connection, false, id, atom(name), XCB_GET_PROPERTY_TYPE_ANY, 0, 4096), nullptr),
            &std::free);
        return reply ? QByteArray(static_cast<const char *>(xcb_get_property_value(reply.get())), xcb_get_property_value_length(reply.get()))
                     : QByteArray();
    }

    static uint32_t number(const QByteArray &bytes)
    {
        uint32_t value = 0;
        if (bytes.size() >= 4)
            memcpy(&value, bytes.constData(), 4);
        return value;
    }

    Window window(xcb_window_t id) const
    {
        QByteArray title = property(id, "_NET_WM_NAME");
        if (title.isEmpty())
            title = property(id, "WM_NAME");
        return {id, number(property(id, "_NET_WM_PID")), QString::fromUtf8(title)};
    }

    int m_screenNumber = 0;
    xcb_connection_t *m_connection;
    xcb_window_t m_root = XCB_NONE;
};

bool isSway()
{
    return qEnvironmentVariableIsSet("SWAYSOCK");
}

bool isKWinOnWayland()
{
    const QDBusConnection bus = QDBusConnection::sessionBus();
    return qEnvironmentVariableIsSet("WAYLAND_DISPLAY") && bus.isConnected()
        && bus.interface()->isServiceRegistered(QStringLiteral("org.kde.KWin")).value();
}

QByteArray sway(const QStringList &arguments)
{
    QProcess process;
    process.setStandardErrorFile(QProcess::nullDevice());
    process.start("swaymsg", arguments);
    if (!process.waitForFinished(1000)) {
        process.kill();
        process.waitForFinished(200);
        return {};
    }
    return process.readAllStandardOutput();
}

void collect(const QJsonObject &node, QList<Window> &windows, std::optional<Window> &active)
{
    if (node.contains(QLatin1String("pid"))) {
        const Window window{quint64(node[QLatin1String("id")].toInteger()), quint32(node[QLatin1String("pid")].toInteger()),
                            node[QLatin1String("name")].toString()};
        windows.append(window);
        if (node[QLatin1String("focused")].toBool())
            active = window;
    }
    for (const char *children : {"nodes", "floating_nodes"}) {
        for (const QJsonValue &child : node[QLatin1String(children)].toArray())
            collect(child.toObject(), windows, active);
    }
}

struct Listing
{
    QList<Window> windows;
    std::optional<Window> active;
};

Listing swayListing()
{
    Listing listing;
    collect(QJsonDocument::fromJson(sway({"-r", "-t", "get_tree"})).object(), listing.windows, listing.active);
    return listing;
}

QList<Window> matching(const QList<Window> &windows, const Wanted &wanted)
{
    QList<Window> found;
    std::copy_if(windows.begin(), windows.end(), std::back_inserter(found),
                 [&wanted](const Window &window) { return wanted.pids.contains(window.pid); });
    return found;
}

std::optional<Window> best(const QList<Window> &windows, const Wanted &wanted)
{
    const QList<Window> found = matching(windows, wanted);
    for (const Window &window : found) {
        if (wanted.id && window.id == wanted.id)
            return window;
    }
    for (const Window &window : found) {
        if (!wanted.title.isEmpty() && window.title.contains(wanted.title))
            return window;
    }
    return found.isEmpty() ? std::nullopt : std::optional(found.first());
}

// KWin has no call for it, but runs scripts that can. Whether one found the
// window it doesn't say. Plasma 6 renamed what it uses.
bool showInKWin(const Wanted &wanted)
{
    QJsonArray pids;
    for (const quint32 pid : wanted.pids)
        pids.append(qint64(pid));
    QTemporaryFile file;
    if (!file.open())
        return false;
    // Your project's name goes in as JSON, so it can't be read as code.
    file.write("const wanted = " + QJsonDocument(QJsonObject{{"pids", pids}, {"title", wanted.title}}).toJson(QJsonDocument::Compact) + R"(;
const isSix = workspace.windowList !== undefined;
const found = (isSix ? workspace.windowList() : workspace.clientList()).filter(w => wanted.pids.includes(w.pid));
const chosen = found.find(w => wanted.title && w.caption.includes(wanted.title)) || found[0];
if (chosen) {
    chosen.minimized = false;
    if (isSix)
        workspace.activeWindow = chosen;
    else
        workspace.activeClient = chosen;
}
)");
    file.flush();

    const QString name = QStringLiteral("stack-nudge-focus");
    const auto call = [](const QString &path, const QString &interface, const QString &method, const QVariantList &arguments) {
        QDBusMessage message = QDBusMessage::createMethodCall(QStringLiteral("org.kde.KWin"), path, interface, method);
        message.setArguments(arguments);
        return QDBusConnection::sessionBus().call(message, QDBus::Block, 1000);
    };
    const QString scripting = QStringLiteral("org.kde.kwin.Scripting");
    const QDBusMessage loaded = call("/Scripting", scripting, "loadScript", {file.fileName(), name});
    const int id = loaded.type() == QDBusMessage::ReplyMessage ? loaded.arguments().value(0, -1).toInt() : -1;
    if (id < 0)
        return false;
    bool hasRun = false;
    for (const QString &path : {QString("/Scripting/Script%1").arg(id), QString("/%1").arg(id)})
        hasRun = hasRun || call(path, "org.kde.kwin.Script", "run", {}).type() == QDBusMessage::ReplyMessage;
    call("/Scripting", scripting, "unloadScript", {name});
    return hasRun;
}

}

bool DesktopWindows::show(const Wanted &wanted)
{
    if (isSway()) {
        const std::optional<Window> window = best(swayListing().windows, wanted);
        return window && !sway({QString("[con_id=%1] focus").arg(window->id)}).isEmpty();
    }
    if (isKWinOnWayland())
        return showInKWin(wanted);
    const XDesktop desktop;
    const std::optional<Window> window = best(desktop.windows(), wanted);
    if (window)
        desktop.activate(xcb_window_t(window->id));
    return window.has_value();
}

bool DesktopWindows::canRaiseThemselves()
{
    return !isSway() && !isKWinOnWayland();
}

qsizetype DesktopWindows::count(const Wanted &wanted)
{
    if (isSway())
        return matching(swayListing().windows, wanted).size();
    return isKWinOnWayland() ? 0 : matching(XDesktop().windows(), wanted).size();
}

std::optional<Window> DesktopWindows::inFront()
{
    if (isSway())
        return swayListing().active;
    return isKWinOnWayland() ? std::nullopt : XDesktop().active();
}
