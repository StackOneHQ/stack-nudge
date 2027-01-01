#include "panelcontroller.h"

#include <QApplication>
#include <QDir>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QTimer>

#include <cstdio>

namespace {

// Ask a copy that's already running to show itself. Listening can't tell us:
// Windows lets two servers share a pipe name.
bool handOffToRunningApp()
{
    QLocalSocket socket;
    socket.connectToServer(EventServer::pipeName());
    if (!socket.waitForConnected(300))
        return false;
    socket.write("show\n");
    socket.waitForBytesWritten(1000);
    if (socket.state() != QLocalSocket::UnconnectedState)
        socket.waitForDisconnected(1000);
    return true;
}

// Renders a page with sample data and exits:
// --screenshot <file.png> [events|history|sessions|resume|usage|graph|settings].
void scheduleScreenshot(PanelController &controller, QQuickWindow *window, const QString &path, const QString &page)
{
    controller.history()->clear();
    const auto add = [&controller](const char *json, int secondsAgo) {
        auto event = *NudgeEvent::parse(json);
        event.timestamp = QDateTime::currentDateTime().addSecs(-secondsAgo);
        controller.store()->append(event);
        controller.history()->append(EventRecord::from(event));
    };
    add(R"({"agent":"codex","event":"stop","title":"Codex","message":"Done","project_path":"/src/infra"})", 2460);
    add(R"({"agent":"claude-code","event":"stop","title":"Claude Code","message":"Done","project_path":"/src/api","last_message":"Tests pass. Want me to open the PR?"})", 720);
    add(R"({"agent":"claude-code","event":"stop","title":"Claude Code","message":"Done","project_path":"/src/docs"})", 180);
    add(R"({"agent":"claude-code","event":"permission","title":"Claude Code","message":"npm test -- --coverage","project_path":"/src/web-app","has_action_button":true})", 20);
    const QDateTime now = QDateTime::currentDateTime();
    AgentSession busy{1, "Ubuntu", "claude", "/home/me/src/web-app", "/home/me"};
    busy.status = "busy";
    busy.lastActivity = now.addSecs(-20);
    busy.contextTokens = 293'000;
    busy.model = "claude-opus-5";
    AgentSession idle{2, "Ubuntu", "claude", "/home/me/src/api", "/home/me"};
    idle.status = "idle";
    idle.lastActivity = now.addSecs(-720);
    idle.contextTokens = 48'200;
    idle.model = "claude-sonnet-5";
    AgentSession codex{3, {}, "codex", "C:\\src\\infra"};
    controller.sessions()->update({busy, idle, codex});
    controller.showSample(page);
    controller.usageProbe()->showSample({
        {"claude", "Ubuntu", "a", "me@example.com", "max",
         {{"Current session", 62, now.addSecs(7200), 5 * 3600}, {"Current week (all models)", 23, now.addDays(3), 7 * 86400}}, {}, now},
        {"codex", "Ubuntu", "b", "me@example.com", "plus",
         {{"Current week", 86, now.addDays(1), 7 * 86400}}, {}, now.addSecs(-600)}});
    UsageHistory::Turns turns;
    for (int i = 0; i < 400; ++i) {
        const int minutes = (i * i * 7 + i * 13) % 1400;
        if (minutes % 400 < 230)
            turns.claude.append({now.addSecs(-60 * minutes), {}, 20, 400 + (i * 977) % 5200, 90'000, 3'000});
    }
    controller.tokenHistory()->showSample(turns);
    QTimer::singleShot(700, window, [window, path] {
        QCoreApplication::exit(window->grabWindow().save(path) ? 0 : 1);
    });
}

}

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("StackNudge"));
    app.setQuitOnLastWindowClosed(false);

    const QStringList args = app.arguments();
    const qsizetype screenshot = args.indexOf(QStringLiteral("--screenshot"));
    const bool takingScreenshot = screenshot > 0 && screenshot + 1 < args.size();
    if (!takingScreenshot && handOffToRunningApp())
        return 0;

    // Samples must not land in your own history.
    if (takingScreenshot)
        qputenv("STACKNUDGE_HOME", QDir::temp().filePath("stack-nudge-screenshot").toUtf8());
    PanelController controller;
    QQmlApplicationEngine engine;
    engine.setInitialProperties({{QStringLiteral("controller"), QVariant::fromValue(&controller)}});
    engine.loadFromModule("StackNudge", "Panel");
    auto *window = engine.rootObjects().isEmpty() ? nullptr : qobject_cast<QQuickWindow *>(engine.rootObjects().first());
    if (!window)
        return 1;
    controller.setWindow(window);

    if (takingScreenshot) {
        scheduleScreenshot(controller, window, args[screenshot + 1], args.value(screenshot + 2, "events"));
    } else if (!controller.listen()) {
        std::fputs("stack-nudge: could not open its pipe\n", stderr);
        return 1;
    }
    return app.exec();
}
