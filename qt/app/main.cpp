#include "panelcontroller.h"
#include "runningapp.h"
#include "startup.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QQmlApplicationEngine>
#include <QTimer>

#include <cstdio>

namespace {

// Run by the uninstaller: nothing should be left calling a program that's gone.
// A WSL distro that isn't running keeps its hooks, and its agents carry on
// without them.
int disconnectEverything()
{
    if (Startup::isEnabled())
        Startup::setEnabled(false);
    RunningApp::quit();
    HookInstaller hooks;
    hooks.disconnectAll([] { QCoreApplication::quit(); });
    QTimer::singleShot(20'000, qApp, &QCoreApplication::quit);
    return QCoreApplication::exec();
}

// Renders a page with sample data and exits:
// --screenshot <file.png> [events|history|sessions|resume|usage|graph|outcomes|tickets|pulls|settings|slack|app|sounds|phrases|widget].
void scheduleScreenshot(PanelController &controller, QQuickWindow *window, const QString &path, const QString &page)
{
    controller.history()->clear();
    QFile::remove(QDir::temp().filePath("stack-nudge-screenshot/handoffs.jsonl"));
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
    NudgeEvent comments = *NudgeEvent::parse(
        R"({"agent":"GitHub","event":"other","source":"github","tag":"review","severity":"action","repo":"o/web-app","pr":88,"url":"https://github.com/o/web-app/pull/88",
            "title":"2 new comments on web-app#88","message":"Could this be one query?","members":[
            {"title":"octocat commented","message":"Could this be one query?","url":"https://github.com/o/web-app/pull/88#r1"},
            {"title":"hubot (bot) commented","message":"Coverage went up by 2%"}]})");
    comments.timestamp = now.addSecs(-300);
    add(R"({"agent":"GitHub","event":"other","source":"github","tag":"ci","severity":"alert","repo":"o/api","pr":41,"url":"https://github.com/o/api/pull/41","title":"CI failing on api#41","message":"Rate limit the login endpoint","key":"ci"})", 90);
    controller.store()->append(comments);
    controller.store()->setExpanded(comments.id, true);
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
    controller.gitHub()->showSample({"me",
        {{88, "Speed up the checkout page", "https://github.com/o/web-app/pull/88", "o/web-app", "CHANGES_REQUESTED", "MERGEABLE", "a", "SUCCESS", false, {}, {}, {}},
         {41, "Rate limit the login endpoint", "https://github.com/o/api/pull/41", "o/api", {}, "CONFLICTING", "b", "FAILURE", false, {}, {}, {}}},
        {{12, "Move the backups to the new bucket", "https://github.com/o/infra/pull/12", "o/infra", "octocat", {}, {"me"}, {}, {}},
         {13, "Bump the base image", "https://github.com/o/infra/pull/13", "o/infra", "hubot", {}, {}, {"Platform"}, {}}}});
    controller.usageProbe()->showSample({
        {"claude", "Ubuntu", "a", "me@example.com", "max",
         {{"Current session", 62, now.addSecs(7200), 5 * 3600}, {"Current week (all models)", 23, now.addDays(3), 7 * 86400}}, {}, now},
        {"codex", "Ubuntu", "b", "me@example.com", "plus",
         {{"Current week", 86, now.addDays(1), 7 * 86400}}, {}, now.addSecs(-600)},
        {"agy", "Ubuntu", {}, {}, {},
         {{"Gemini \u00B7 current session", 35, now.addSecs(9000), 5 * 3600}, {"Gemini \u00B7 current week", 12, now.addDays(5), 7 * 86400}}, {}, now},
        {"pi", {}, {}, {}, "budget",
         {{"qwen3-coder \u00B7 today", 64, now.addSecs(30'000), 86400, "320K of 500K tokens"}}, {}, now}});
    UsageHistory::Turns turns;
    for (int i = 0; i < 400; ++i) {
        const int minutes = (i * i * 7 + i * 13) % 1400;
        if (minutes % 400 < 230)
            turns.claude.append({now.addSecs(-60 * minutes), {}, 20, 400 + (i * 977) % 5200, 90'000, 3'000});
    }
    controller.tokenHistory()->showSample(turns);
    const auto did = [&now](const char *id, const char *agent, const char *repo, const char *branch, qint64 tokens, int files, int hours) {
        Handoff h;
        h.sessionId = id; h.agent = agent; h.distro = "Ubuntu"; h.repo = repo; h.branch = branch;
        h.tokens = tokens; h.files = files; h.insertions = files * 31; h.deletions = files * 9;
        h.model = h.agent == "codex" ? "gpt-5-codex" : "claude-opus-5";
        h.updatedAt = now.addSecs(-3600 * hours);
        return h;
    };
    const QList<Handoff> work{did("a", "claude", "/src/web-app", "eng-142/faster-checkout", 612'000, 0, 30),
                              did("b", "codex", "/src/web-app", "eng-142/checkout-tests", 148'000, 3, 5),
                              did("c", "claude", "/src/api", "eng-151/login", 274'000, 7, 1),
                              did("d", "claude", "/src/docs", "typos", 41'000, 0, 50)};
    Outcomes::State outcome;
    outcome.status = {{work[1].branchKey(), Outcomes::Status::Committed}, {work[2].branchKey(), Outcomes::Status::NeedsReview},
                      {work[3].branchKey(), Outcomes::Status::Merged}};
    outcome.pulls = {{work[0].branchKey(), {88, "https://github.com/o/r/pull/88", PullRequest::State::Merged}}};
    controller.outcomeProbe()->showSample(work, outcome);
    QTimer::singleShot(700, window, [window, path] {
        QCoreApplication::exit(window->grabWindow().save(path) ? 0 : 1);
    });
}

}

int main(int argc, char *argv[])
{
#if defined(Q_OS_LINUX)
    // Wayland lets no app say where its windows go or keep one on top. XWayland
    // does, where there is one.
    if (!qEnvironmentVariableIsSet("QT_QPA_PLATFORM") && qEnvironmentVariableIsSet("DISPLAY"))
        qputenv("QT_QPA_PLATFORM", "xcb;wayland");
#endif
    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("StackNudge"));
    app.setQuitOnLastWindowClosed(false);

    const QStringList args = app.arguments();
    const qsizetype screenshot = args.indexOf(QStringLiteral("--screenshot"));
    const bool takingScreenshot = screenshot > 0 && screenshot + 1 < args.size();
    if (args.contains(QStringLiteral("--quit")))
        return RunningApp::quit() ? 0 : 1;
    if (args.contains(QStringLiteral("--uninstall")))
        return disconnectEverything();
    // A newly installed copy takes over from one run from somewhere else.
    if (args.contains(QStringLiteral("--replace")))
        RunningApp::quit();
    if (!takingScreenshot && RunningApp::show())
        return 0;

    // Samples must not land in your own history.
    if (takingScreenshot) {
        qputenv("STACKNUDGE_HOME", QDir::temp().filePath("stack-nudge-screenshot").toUtf8());
        Config::load().set("STACKNUDGE_GITHUB_ACTIVITY", "true");
    }
    PanelController controller;
    QQmlApplicationEngine engine;
    engine.setInitialProperties({{QStringLiteral("controller"), QVariant::fromValue(&controller)}});
    engine.loadFromModule("StackNudge", "Panel");
    auto *window = engine.rootObjects().isEmpty() ? nullptr : qobject_cast<QQuickWindow *>(engine.rootObjects().first());
    if (!window)
        return 1;
    controller.setWindow(window);
    engine.loadFromModule("StackNudge", "Widget");
    auto *widget = qobject_cast<QQuickWindow *>(engine.rootObjects().last());
    if (widget)
        controller.setWidget(widget);

    if (takingScreenshot) {
        const QString page = args.value(screenshot + 2, "events");
        const bool floating = page == "widget" && widget;
        if (floating)
            widget->show();
        scheduleScreenshot(controller, floating ? widget : window, args[screenshot + 1], page);
    } else if (!controller.listen()) {
        std::fputs("stack-nudge: could not open its pipe\n", stderr);
        return 1;
    }
    return app.exec();
}
