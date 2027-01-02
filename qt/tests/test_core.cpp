#include "agentquestion.h"
#include "agentsession.h"
#include "config.h"
#include "eventlog.h"
#include "eventserver.h"
#include "eventstore.h"
#include "githubfeed.h"
#include "hookpayload.h"
#include "hooksetup.h"
#include "keyactions.h"
#include "kokorovoices.h"
#include "logins.h"
#include "outcomes.h"
#include "panelplacement.h"
#include "phrases.h"
#include "platform.h"
#include "sessionlaunch.h"
#include "sessionstore.h"
#include "settingsmodel.h"
#include "slack.h"
#include "update.h"
#include "usage.h"
#include "usagehistory.h"

#include <QJsonDocument>
#include <QLocalSocket>
#include <QProcess>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QTimeZone>

using Keys::Action;

class TestCore : public QObject
{
    Q_OBJECT

private:
    static NudgeEvent event(const QString &message, const QString &session = QStringLiteral("s"),
                            NudgeEvent::Kind kind = NudgeEvent::Kind::Stop)
    {
        NudgeEvent e;
        e.agent = QStringLiteral("claude-code");
        e.title = QStringLiteral("Claude Code");
        e.message = message;
        e.sessionId = session;
        e.kind = kind;
        e.isBlocking = kind == NudgeEvent::Kind::Permission;
        e.timestamp = QDateTime::currentDateTime();
        return e;
    }

private slots:
    // The cases in Tests/StackNudgePanelCoreTests/AgentQuestionTests.swift.
    void question_data()
    {
        QTest::addColumn<QString>("reply");
        QTest::addColumn<QString>("expected");
        QTest::newRow("whole") << "Should I raise it?" << "Should I raise it?";
        QTest::newRow("last sentence") << "Tests pass. Want me to open the PR?\n\n" << "Want me to open the PR?";
        QTest::newRow("asked then moved on") << "Which one did you mean?\n\nI went with the first. Done." << "";
        QTest::newRow("statement") << "Raised #291." << "";
        QTest::newRow("empty") << "" << "";
        QTest::newRow("bare mark") << "?" << "";
        QTest::newRow("bold") << "**Want me to go ahead?**" << "Want me to go ahead?";
        QTest::newRow("list") << "Options:\n- Rebase now\n- Or wait for CI?" << "Or wait for CI?";
        QTest::newRow("numbered") << "1. Merge it?" << "Merge it?";
        QTest::newRow("quote") << "> Ship it?" << "Ship it?";
        QTest::newRow("parens") << "(Or should I leave it?)" << "Or should I leave it?";
        QTest::newRow("code block") << "Shall I run this?\n\n```bash\nmake release\n```\n" << "Shall I run this?";
        QTest::newRow("only code") << "```\nonly code?\n```" << "";
        QTest::newRow("cut mid-block") << "cut off mid-block\nis this?\n```" << "";
        QTest::newRow("crlf") << "Done.\r\nShip it?\r\n" << "Ship it?";
    }
    void question()
    {
        QFETCH(QString, reply);
        QTEST(AgentQuestion::question(reply), "expected");
    }
    void longQuestionIsCut()
    {
        const QString cut = AgentQuestion::question(QStringLiteral("word ").repeated(60) + QStringLiteral("ok?"));
        QCOMPARE(cut.size(), AgentQuestion::maxLength);
        QVERIFY(cut.endsWith(QChar(0x2026)));
    }

    void blockable_data()
    {
        QTest::addColumn<QString>("agent");
        QTest::addColumn<QString>("kind");
        QTest::addColumn<QByteArray>("json");
        QTest::addColumn<bool>("expected");
        QTest::newRow("tool") << "claude-code" << "permission" << QByteArray(R"({"tool_name":"Bash"})") << true;
        QTest::newRow("codex") << "codex" << "permission" << QByteArray(R"({"tool_name":"shell"})") << true;
        QTest::newRow("question") << "claude-code" << "permission" << QByteArray(R"({"tool_name":"AskUserQuestion"})") << false;
        QTest::newRow("plan") << "claude-code" << "permission" << QByteArray(R"({"tool_name":"ExitPlanMode"})") << false;
        QTest::newRow("no tool name") << "claude-code" << "permission" << QByteArray("{}") << false;
        QTest::newRow("tool name isn't a string") << "claude-code" << "permission" << QByteArray(R"({"tool_name":7})") << false;
        QTest::newRow("truncated") << "claude-code" << "permission" << QByteArray("{\"tool_name\":\"Ba") << false;
        QTest::newRow("gemini can't take an answer") << "gemini" << "permission" << QByteArray(R"({"tool_name":"x"})") << false;
        QTest::newRow("stop") << "claude-code" << "stop" << QByteArray(R"({"tool_name":"Bash"})") << false;
    }
    void blockable()
    {
        QFETCH(QString, agent);
        QFETCH(QString, kind);
        QFETCH(QByteArray, json);
        const HookPayload payload(agent, kind, json);
        QTEST(payload.isBlockable(), "expected");
        QCOMPARE(payload.toWire({}).value(QLatin1String("has_action_button")).toBool(), payload.isBlockable());
    }

    void permissionMessage_data()
    {
        QTest::addColumn<QByteArray>("json");
        QTest::addColumn<QString>("expected");
        QTest::newRow("bash") << QByteArray(R"({"tool_name":"Bash","tool_input":{"command":"npm test\nrm x"}})") << "npm test";
        QTest::newRow("edit") << QByteArray(R"({"tool_name":"Edit","tool_input":{"file_path":"/a/b/c.txt"}})") << "Edit: c.txt";
        QTest::newRow("windows path") << QByteArray(R"({"tool_name":"Write","tool_input":{"file_path":"C:\\a\\c.txt"}})") << "Write: c.txt";
        QTest::newRow("patch") << QByteArray(R"({"tool_name":"apply_patch","tool_input":"*** Begin Patch\n*** Update File: src/x.rs\n@@"})") << "apply_patch: x.rs";
        QTest::newRow("question") << QByteArray(R"({"tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which?"}]}})") << "Which?";
        QTest::newRow("other") << QByteArray(R"({"tool_name":"WebFetch"})") << "WebFetch";
        QTest::newRow("nothing") << QByteArray() << "Waiting for your approval";
    }
    void permissionMessage()
    {
        QFETCH(QByteArray, json);
        QTEST(HookPayload(QStringLiteral("claude-code"), QStringLiteral("permission"), json).message(), "expected");
    }

    void subagentIsNamed()
    {
        const auto title = [](const char *json) {
            return HookPayload(QStringLiteral("claude-code"), QStringLiteral("permission"), json).title();
        };
        QCOMPARE(title(R"({"agent_id":"1","agent_type":"plugin:reviewer"})"), QStringLiteral("Claude Code \u00B7 reviewer"));
        QCOMPARE(title(R"({"agent_id":"1"})"), QStringLiteral("Claude Code \u00B7 subagent"));
        QCOMPARE(title(R"({"agent_type":"main"})"), QStringLiteral("Claude Code"));
    }

    void backgroundSubagent()
    {
        const HookPayload stop(QStringLiteral("claude-code"), QStringLiteral("stop"), "{}");
        const QByteArray launch = R"({"message":{"content":[{"type":"tool_use","name":"Task","id":"t1"}]}})";
        const QByteArray finished = R"({"message":{"content":"<task-notification><tool-use-id>t1</tool-use-id>"}})";
        const QByteArray other = R"({"message":{"content":[{"type":"tool_use","name":"Bash","id":"b"}]}})";
        QVERIFY(stop.backgroundSubagentPending(launch));
        QVERIFY(!stop.backgroundSubagentPending(launch + '\n' + finished));
        QVERIFY(!stop.backgroundSubagentPending(launch + '\n' + other));
        QVERIFY(!stop.backgroundSubagentPending("not json"));
    }

    void wslPaths()
    {
        QCOMPARE(HookPayload::windowsPath(QStringLiteral("/home/a/t.jsonl"), QStringLiteral("Ubuntu")),
                 QStringLiteral("\\\\wsl$\\Ubuntu\\home\\a\\t.jsonl"));
        QCOMPARE(HookPayload::windowsPath(QStringLiteral("C:\\a"), QStringLiteral("Ubuntu")), QStringLiteral("C:\\a"));
        QCOMPARE(HookPayload::windowsPath(QStringLiteral("/a"), {}), QStringLiteral("/a"));
    }

    void headless()
    {
        QVERIFY(HookPayload::isHeadless(QStringLiteral("claude-code"), QStringLiteral("sdk-cli")));
        QVERIFY(!HookPayload::isHeadless(QStringLiteral("claude-code"), QStringLiteral("cli")));
        QVERIFY(!HookPayload::isHeadless(QStringLiteral("codex"), QStringLiteral("sdk-cli")));
    }

    void wireRoundTrip()
    {
        const HookPayload payload(QStringLiteral("claude-code"), QStringLiteral("stop"),
            R"({"cwd":"/home/a/web-app","session_id":"abc","last_assistant_message":"Done. Ship it?"})");
        const auto parsed = NudgeEvent::parse(QJsonDocument(payload.toWire({})).toJson(QJsonDocument::Compact));
        QVERIFY(parsed);
        QCOMPARE(parsed->projectName(), QStringLiteral("web-app"));
        QCOMPARE(parsed->message, QStringLiteral("Ship it?"));
        QVERIFY(parsed->asksQuestion);
        QVERIFY(!parsed->isBlocking);
    }

    void malformedLinesAreRefused()
    {
        QVERIFY(!NudgeEvent::parse("nonsense"));
        QVERIFY(!NudgeEvent::parse(R"({"agent":"a","event":"stop","title":"t"})"));
        const auto badPids = NudgeEvent::parse(
            R"({"agent":"a","event":"stop","title":"t","message":"m","tab_pid":-1,"terminal_pid":99999999999})");
        QVERIFY(badPids);
        QCOMPARE(badPids->tabPid, 0u);
        QCOMPARE(badPids->terminalPid, 0u);
        // Only a permission prompt can block, whatever it claims.
        QVERIFY(!NudgeEvent::parse(R"({"agent":"a","event":"stop","title":"t","message":"m","has_action_button":true})")->isBlocking);
    }

    void storeDropsRepeatsButNotPrompts()
    {
        EventStore store;
        QVERIFY(store.append(event(QStringLiteral("Done"))));
        QVERIFY(!store.append(event(QStringLiteral("Done"))));
        QVERIFY(store.append(event(QStringLiteral("ls"), QStringLiteral("s"), NudgeEvent::Kind::Permission)));
        QVERIFY(store.append(event(QStringLiteral("ls"), QStringLiteral("s"), NudgeEvent::Kind::Permission)));
        QCOMPARE(store.count(), 3);
    }

    void storeCapsEachSession()
    {
        EventStore store;
        QSignalSpy dropped(&store, &EventStore::dropped);
        store.append(event(QStringLiteral("other"), QStringLiteral("quiet")));
        for (int i = 0; i < 7; ++i)
            store.append(event(QString::number(i), QStringLiteral("chatty")));
        QCOMPARE(store.count(), 6);
        QCOMPARE(dropped.count(), 2);
    }

    void storeSelection()
    {
        EventStore store;
        store.append(event(QStringLiteral("old")));
        store.append(event(QStringLiteral("new")));
        QCOMPARE(store.selectedIndex(), 0);
        store.moveSelection(5);
        QCOMPARE(store.selectedIndex(), 1);
        store.remove(store.selected()->id);
        QCOMPARE(store.selected()->message, QStringLiteral("new"));
        store.remove(store.selected()->id);
        QVERIFY(!store.selected());
        store.moveSelection(1);
        QCOMPARE(store.selectedIndex(), -1);
    }

    void storePending()
    {
        EventStore store;
        store.append(event(QStringLiteral("done")));
        store.append(event(QStringLiteral("ls"), QStringLiteral("s"), NudgeEvent::Kind::Permission));
        QCOMPARE(store.pendingCount(), 2);
        store.markAllRead();
        QCOMPARE(store.pendingCount(), 1);
        store.setBlocking(store.selected()->id, false);
        QCOMPARE(store.pendingCount(), 0);
    }

    void eventKeys_data()
    {
        QTest::addColumn<int>("key");
        QTest::addColumn<int>("modifiers");
        QTest::addColumn<bool>("repeat");
        QTest::addColumn<int>("expected");   // -1: left to Qt
        const auto row = [](const char *name, int key, Qt::KeyboardModifiers modifiers, bool repeat,
                            std::optional<Action> action) {
            QTest::newRow(name) << key << int(modifiers) << repeat << (action ? int(*action) : -1);
        };
        row("enter", Qt::Key_Return, {}, false, Action::Primary);
        row("numpad enter", Qt::Key_Enter, Qt::KeypadModifier, false, Action::Primary);
        row("held enter", Qt::Key_Return, {}, true, Action::Swallow);
        row("held backspace", Qt::Key_Backspace, {}, true, Action::Swallow);
        row("held arrow", Qt::Key_Down, {}, true, Action::MoveDown);
        row("ctrl up", Qt::Key_Up, Qt::ControlModifier, false, Action::JumpFirst);
        row("ctrl enter", Qt::Key_Return, Qt::ControlModifier, false, std::nullopt);
        row("shift enter", Qt::Key_Return, Qt::ShiftModifier, false, std::nullopt);
        row("s", Qt::Key_S, {}, false, Action::Snooze5);
        row("shift s", Qt::Key_S, Qt::ShiftModifier, false, Action::Snooze15);
        row("ctrl s", Qt::Key_S, Qt::ControlModifier, false, std::nullopt);
        row("unbound", Qt::Key_X, {}, false, std::nullopt);
    }
    void eventKeys()
    {
        QFETCH(int, key);
        QFETCH(int, modifiers);
        QFETCH(bool, repeat);
        const auto action = Keys::events(key, Qt::KeyboardModifiers(modifiers), repeat);
        QTEST(action ? int(*action) : -1, "expected");
    }

    void hotkeys()
    {
#ifdef Q_OS_MACOS
        QCOMPARE(HotkeySpec::parse(QStringLiteral("cmd+opt+n"))->label(), QStringLiteral("Cmd+Opt+N"));
        QCOMPARE(HotkeySpec::fromKey(Qt::Key_N, Qt::ControlModifier | Qt::AltModifier)->spec(), QStringLiteral("cmd+opt+n"));
#else
        QCOMPARE(HotkeySpec::parse(QStringLiteral("cmd+opt+n"))->label(), QStringLiteral("Ctrl+Alt+N"));
#endif
        QCOMPARE(HotkeySpec::parse(QStringLiteral("Ctrl + Shift + 7"))->label(), QStringLiteral("Ctrl+Shift+7"));
        for (const char *bad : {"", "n", "shift+n", "ctrl", "ctrl+f99", "ctrl+a+b"})
            QVERIFY2(!HotkeySpec::parse(QLatin1String(bad)), bad);
    }

    void globalKeysComeBeforeTheField()
    {
        using namespace Qt;
        const Keys::Focus field{true, false, false};
        const Keys::Focus emptyField{true, true, false};
        const Keys::Focus recording{false, false, true};
        QCOMPARE(Keys::global(Key_Escape, NoModifier), Action::Hide);
        QCOMPARE(Keys::global(Key_Escape, NoModifier, field), Action::CancelField);
        QCOMPARE(Keys::global(Key_Escape, NoModifier, recording), Action::CancelField);
        QVERIFY(!Keys::global(Key_Escape, ControlModifier, recording));
        QVERIFY(!Keys::global(Key_Backspace, NoModifier, field));
        QCOMPARE(Keys::global(Key_Backspace, NoModifier, emptyField), Action::CancelField);
        QVERIFY(!Keys::global(Key_Backspace, NoModifier));
        QCOMPARE(Keys::global(Key_Right, ControlModifier, field), Action::NextTab);
        QVERIFY(!Keys::global(Key_Right, ControlModifier, recording));
        QVERIFY(!Keys::global(Key_Right, NoModifier));
        QCOMPARE(Keys::global(Key_Comma, ControlModifier), Action::OpenSettings);
        QCOMPARE(Keys::tabNumber(Key_3, ControlModifier), 2);
        QCOMPARE(Keys::tabNumber(Key_3, NoModifier), -1);
    }

    // Only Events may answer a prompt, so no other page may leave ⏎ to it.
    void pagesKeepTheirKeys()
    {
        using namespace Qt;
        QCOMPARE(Keys::sessions(Key_Backspace, ControlModifier, false), Action::Kill);
        QCOMPARE(Keys::sessions(Key_Backspace, ControlModifier, true), Action::Swallow);
        QCOMPARE(Keys::sessions(Key_Backspace, NoModifier, false), Action::Swallow);
        QCOMPARE(Keys::sessions(Key_N, NoModifier, false), Action::Rename);
        QCOMPARE(Keys::sessions(Key_M, NoModifier, true), Action::Swallow);
        QCOMPARE(Keys::usage(Key_R, NoModifier, false), Action::Refresh);
        QCOMPARE(Keys::usage(Key_R, NoModifier, true), Action::Swallow);
        QCOMPARE(Keys::usage(Key_Return, NoModifier, false), Action::StepForward);
        QCOMPARE(Keys::history(Key_M, NoModifier, false, "m"), Action::TypeInFilter);
        QCOMPARE(Keys::history(Key_Left, NoModifier, false, {}), Action::Back);
        QCOMPARE(Keys::history(Key_Right, NoModifier, false, {}), Action::Swallow);
        QCOMPARE(Keys::history(Key_Slash, NoModifier, false, "/"), Action::FocusFilter);
        QCOMPARE(Keys::history(Key_Return, NoModifier, true, "\r"), Action::Swallow);
        QCOMPARE(Keys::events(Key_H, NoModifier, false), Action::History);
        // Arrows never change a value that isn't being picked.
        QCOMPARE(Keys::settings(Key_Right, NoModifier, false, true, false), Action::Swallow);
        QCOMPARE(Keys::settings(Key_Right, NoModifier, false, true, true), Action::StepForward);
        QCOMPARE(Keys::settings(Key_Left, NoModifier, false, true, true), Action::StepBack);
        QCOMPARE(Keys::settings(Key_Left, NoModifier, false, true, false), Action::Back);
        QCOMPARE(Keys::settings(Key_Return, NoModifier, false, false, false), Action::Enter);
        QCOMPARE(Keys::settings(Key_Space, NoModifier, true, true, false), Action::Swallow);
        QCOMPARE(Keys::settings(Key_Backtab, ShiftModifier, false, true, false), Action::MoveUp);
    }

    void configKeepsWhatItDoesntKnow()
    {
        QTemporaryDir folder;
        const QString path = folder.filePath("sub/config");
        Config config = Config::load(path);
        QVERIFY(config.set("A", "1"));
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write("# mine\nA=1\n\nB=\"two words\"\n");
        file.close();
        QVERIFY(config.set("A", "2"));
        QVERIFY(config.set("C", "false"));
        QVERIFY(file.open(QIODevice::ReadOnly));
        QCOMPARE(file.readAll(), QByteArray("# mine\nA=2\n\nB=\"two words\"\nC=false\n"));
        config = Config::load(path);
        QCOMPARE(config.text("B"), QString("two words"));
        QVERIFY(!config.flag("C", true));
        QVERIFY(config.flag("D", true));
        QCOMPARE(config.choice("A", {1, 5, 9}, 9), 1);
        QCOMPARE(config.choice("Z", {1, 5, 9}, 9), 9);
    }

    void agentsInTheProcessList()
    {
        using AgentSessions::detectAgent;
        QCOMPARE(detectAgent({"claude", "--resume", "abc"}), QString("claude"));
        QCOMPARE(detectAgent({"C:\\Users\\me\\.local\\bin\\claude.exe"}), QString("claude"));
        QCOMPARE(detectAgent({"node", "/usr/lib/node_modules/@openai/codex/bin/codex.js"}), QString("codex"));
        QCOMPARE(detectAgent({"node", "--no-warnings", "/opt/gemini-cli/dist/index.js"}), QString("gemini"));
        QCOMPARE(detectAgent({"node", "C:\\npm\\node_modules\\@earendil-works\\pi-coding-agent\\dist\\bundle\\cli.js"}), QString("pi"));
        QCOMPARE(detectAgent({"pi"}), QString("pi"));
        QCOMPARE(detectAgent({"node", "/usr/lib/node_modules/@google/antigravity-cli/index.js"}), QString("agy"));
        QCOMPARE(detectAgent({"node", "/home/pi/server.js"}), QString());
        QCOMPARE(detectAgent({"codex", "-c", "features.x=true", "app-server"}), QString());
        QCOMPARE(detectAgent({"claude", "daemon", "run"}), QString());
        QCOMPARE(detectAgent({"/bin/bash", "-c", "claude"}), QString());
        QCOMPARE(detectAgent({"node", "server.js", "codex"}), QString());
        QCOMPARE(detectAgent({}), QString());
    }

    void sessionsInADistro()
    {
        const QByteArray scan =
            "H\t/home/me\n"
            "P\t10\t/dev/pts/1\t/home/me/src/app\tclaude\x1f--resume\x1f" "abc\n"
            "J\t10\t{\"sessionId\":\"s-1\",\"status\":\"busy\",\"updatedAt\":1700000000000,\"name\":\"app-12\",\"nameSource\":\"derived\"}\n"
            "U\t10\t{\"type\":\"assistant\",\"message\":{\"model\":\"claude-haiku-4-5-20251001\",\"usage\":"
            "{\"input_tokens\":3,\"cache_creation_input_tokens\":1000,\"cache_read_input_tokens\":47000}}}\x1f"
            "{\"type\":\"assistant\",\"message\":{\"model\":\"<synthetic>\",\"usage\":{\"input_tokens\":0}}}\x1f\n"
            "P\t11\t/dev/pts/2\t/srv\tclaude\x1f-p\n"
            "J\t11\t{\"sessionId\":\"s-2\",\"entrypoint\":\"sdk-cli\"}\n"
            "P\t12\t/dev/pts/3\t/srv/x\tnode\x1f/usr/bin/codex\n"
            "P\t13\t/dev/pts/3\t/srv/x\t/usr/lib/codex/codex\n"
            "P\t14\t/dev/pts/4\t/srv/y\tvim\x1f" "claude.md\n";
        const QList<AgentSession> sessions = AgentSessions::parseScan(scan, "Ubuntu");
        QCOMPARE(sessions.size(), 2);
        QCOMPARE(sessions[0].sessionId, QString("s-1"));
        QCOMPARE(sessions[0].displayPath(), QString("~/src/app"));
        QCOMPARE(sessions[0].agentName, QString());
        QCOMPARE(sessions[0].contextLabel(), QStringLiteral("48K tokens \u00B7 haiku-4-5"));
        QCOMPARE(sessions[1].pid, 12);
        QCOMPARE(sessions[1].agent, QString("codex"));
    }

    void sessionsComeAndGo()
    {
        const QDateTime now = QDateTime::currentDateTime();
        AgentSession a{1, "Ubuntu", "claude", "/a"};
        AgentSession b{2, "Ubuntu", "claude", "/b"};
        a.lastActivity = b.lastActivity = now;
        b.status = "busy";
        SessionStore store;
        store.update({a, b}, now);
        QCOMPARE(store.selected()->pid, 2);     // busy first
        store.moveSelection(1);
        QCOMPARE(store.selected()->pid, 1);
        store.update({a}, now.addSecs(5));
        QCOMPARE(store.count(), 2);
        QCOMPARE(store.liveCount(), 1);
        QCOMPARE(store.selected()->pid, 1);     // the selection follows its row
        store.update({a}, now.addSecs(40));
        QCOMPARE(store.count(), 1);
        store.update({a}, now.addDays(2));
        QVERIFY(store.selected()->isDormant(now.addDays(2)));
    }

    void sessionNamesAndMutes()
    {
        QTemporaryDir folder;
        const QString path = folder.filePath("sessions.json");
        AgentSession first{1, "Ubuntu", "claude", "/src/app"};
        first.sessionId = "s-1";
        AgentSession second = first;
        second.pid = 2;
        second.sessionId = "s-2";
        NudgeEvent event = *NudgeEvent::parse(
            R"({"agent":"claude-code","event":"stop","title":"t","message":"m","project_path":"/src/app","claude_session_id":"s-1"})");
        {
            SessionStore store(path);
            store.update({first, second});
            store.rename(first, " parser ");
            store.toggleMuted(first);
            QCOMPARE(store.displayName(second), QString("app"));
            QVERIFY(!store.isMuted(second));
        }
        SessionStore store(path);
        QCOMPARE(store.nameFor(event), QString("parser"));
        QVERIFY(store.isMuted(event));
        store.update({first, second});
        // It has changed folder since, but it's still that session.
        event.projectPath = "/src/app/sub";
        QCOMPARE(store.nameFor(event), QString("parser"));
        QVERIFY(store.isMuted(event));
        store.toggleMuted(first);
        store.rename(first, "");
        QCOMPARE(store.displayName(first), QString("app"));
        QVERIFY(!store.isMuted(event));
    }

    void claudeUsageText()
    {
        const QTimeZone london("Europe/London");
        QVERIFY(london.isValid());
        const QDateTime now(QDate(2027, 1, 1), QTime(20, 0), london);
        const auto tiers = Usage::parseClaudeText(QStringLiteral(
            "You are using your subscription\n\n"
            "Current session: 1% used \u00B7 30m of 5h \u00B7 resets Jan 2, 12:30am (Europe/London)\n"
            "Current week (all models): 23% used \u00B7 resets Jan 7 at 10pm (Europe/London)\n"
            "Current week (Fable): 0% used\n"), now);
        QCOMPARE(tiers.size(), 3);
        QCOMPARE(tiers[0].resetsAt, QDateTime(QDate(2027, 1, 2), QTime(0, 30), london));
        QCOMPARE(tiers[1].resetsAt, QDateTime(QDate(2027, 1, 7), QTime(22, 0), london));
        QCOMPARE(tiers[1].name, QString("Current week (all models)"));
        QVERIFY(!tiers[2].resetsAt.isValid());
        QCOMPARE(qRound(tiers[0].elapsed(now) * 100), 10);
        QCOMPARE(tiers[1].paceWarning(now), QString("10% ahead of pace"));
        QCOMPARE(tiers[0].paceWarning(now), QString());
        // Last year's, read just after midnight.
        QCOMPARE(Usage::parseReset("Dec 31, 11pm (Europe/London)", now).date(), QDate(2026, 12, 31));
        QCOMPARE(Usage::parseReset("12:30am (Europe/London)", now), tiers[0].resetsAt);
        QVERIFY(!Usage::parseReset("soon", now).isValid());
    }

    void claudeUsageFallsBackToItsOwnCache()
    {
        const QDateTime now = QDateTime::currentDateTime();
        const auto output = [](const char *owner) {
            return QByteArray("\x1e" "config\n{\"oauthAccount\":{\"accountUuid\":\"a\",\"emailAddress\":\"me@x.com\",\"organizationName\":\"Acme\"},"
                              "\"cachedUsageUtilization\":{\"fetchedAtMs\":1700000000000,\"accountUuid\":\"") + owner
                + "\",\"utilization\":{\"five_hour\":{\"utilization\":31,\"resets_at\":\"2027-01-02T00:30:00.123456+00:00\"},\"seven_day\":null}}}\n"
                  "\x1e" "found\nyes\n\x1e" "auth\n{\"subscriptionType\":\"max\"}\n\x1e" "usage\n\n";
        };
        const UsageReading reading = Usage::parseClaude(output("a"), now);
        QCOMPARE(reading.account, QStringLiteral("me@x.com \u00B7 Acme"));
        QCOMPARE(reading.plan, QString("max"));
        QCOMPARE(reading.tiers.size(), 1);
        QCOMPARE(reading.tiers[0].used, 31.0);
        QVERIFY(reading.tiers[0].resetsAt.isValid());
        QVERIFY(reading.measuredAt != now);
        QVERIFY(!Usage::parseClaude(output("b"), now).problem.isEmpty());
    }

    void codexUsage()
    {
        const QDateTime now = QDateTime::currentDateTime();
        const QByteArray account = R"({"id":4,"result":{"account":{"type":"chatgpt","email":"me@x.com","planType":"plus"}}})" "\n";
        const QByteArray refused = R"({"id":2,"error":{"code":-32600,"message":"expected unit"}})" "\n";
        const QByteArray limits = R"({"id":3,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1900000000},"secondary":{"usedPercent":40,"windowDurationMins":10080}}}})" "\n";
        UsageReading reading;
        QVERIFY(!Usage::parseCodex(account + refused, now, reading));
        QVERIFY(Usage::parseCodex(account + limits + refused, now, reading));
        QCOMPARE(reading.tiers.size(), 2);
        QCOMPARE(reading.tiers[0].name, QString("Current session"));
        QCOMPARE(reading.tiers[1].name, QString("Current week"));
        UsageReading expired;
        QVERIFY(Usage::parseCodex(account + refused + R"({"id":3,"error":{"message":"401 Unauthorized"}})" "\n", now, expired));
        QVERIFY(expired.problem.contains("codex login"));
        // The same account in Windows and WSL is one card, the one that answered.
        const auto merged = Usage::distinct({expired, reading});
        QCOMPARE(merged.size(), 1);
        QCOMPARE(merged[0].tiers.size(), 2);
    }

    void historyKeepsSearchesAndExpires()
    {
        QTemporaryDir folder;
        const QString path = folder.filePath("events.jsonl");
        NudgeEvent event = *NudgeEvent::parse(
            R"({"agent":"codex","event":"stop","title":"Codex","message":"m","project_path":"/src/api","last_message":"All done. Shall I push?"})");
        {
            EventLog log(path);
            EventRecord old = EventRecord::from(event);
            old.at = QDateTime::currentDateTime().addDays(-40);
            log.append(old);
            event.timestamp = QDateTime::currentDateTime().addSecs(-5);
            log.append(EventRecord::from(event));
            event.message = "Fix the lexer";
            event.asksQuestion = false;
            event.timestamp = QDateTime::currentDateTime();
            log.append(EventRecord::from(event));
        }
        QFile file(path);
        QVERIFY(file.open(QIODevice::Append));
        file.write("{\"at\":17000");      // a line cut short by a crash
        file.close();
        EventLog log(path);
        QCOMPARE(log.total(), 2);
        QCOMPARE(log.selected()->message, QString("Fix the lexer"));
        log.setQuery("QUESTION");
        QCOMPARE(log.count(), 1);
        QVERIFY(log.selected()->question);
        log.setQuery("nope");
        QVERIFY(!log.selected());
        log.clear();
        QVERIFY(!file.exists());
    }

    void hooksGoInAndComeOut()
    {
        using namespace HookSetup;
        const QString program = wslProgram("/mnt/c/Program Files/StackNudge/stack-nudge-hook.exe");
        const QByteArray mine = R"({"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}],"PreToolUse":[]}})";
        QCOMPARE(state(mine, "claude-code", program), State::Missing);
        const QByteArray with = connected(mine, "claude-code", program);
        QCOMPARE(state(with, "claude-code", program), State::Connected);
        QVERIFY(with.contains("say done"));
        QCOMPARE(connected(with, "claude-code", program), with);
        // Moved since.
        const QString moved = wslProgram("/mnt/c/new/stack-nudge-hook.exe");
        QCOMPARE(state(with, "claude-code", moved), State::Outdated);
        QCOMPARE(connected(with, "claude-code", moved).count("stack-nudge-hook.exe"), 2);
        QCOMPARE(QJsonDocument::fromJson(disconnected(with, "claude-code")), QJsonDocument::fromJson(mine));
        QCOMPARE(QJsonDocument::fromJson(disconnected(connected({}, "codex", program), "codex")).object(), QJsonObject());
        // A wrapper around ours is the user's.
        const QByteArray wrapped = R"({"hooks":{"Stop":[{"hooks":[{"command":"/x/stack-nudge-hook.exe claude-code stop >> log"}]}]}})";
        QCOMPARE(state(wrapped, "claude-code", program), State::Missing);
        QVERIFY(disconnected(wrapped, "claude-code").contains(">> log"));
        for (const char *bad : {"not json", "[]", R"({"hooks":[]})", R"({"hooks":{"Stop":{}}})"}) {
            QCOMPARE(state(bad, "claude-code", program), State::Unreadable);
            QVERIFY(connected(bad, "claude-code", program).isEmpty());
        }
        QCOMPARE(localProgram("C:\\a b\\stack-nudge-hook.exe"), QString("\"C:/a b/stack-nudge-hook.exe\""));
    }

    void otherLogins()
    {
        QTemporaryDir home;
        for (const char *file : {".claude.json", ".claude-work/.claude.json", "accounts/me/.claude.json", ".codex/auth.json",
                                 ".codex/version.json", "work/.codex/auth.json", "work/.codex/version.json",
                                 ".pi/agent/auth.json", "a/b/c/.claude.json", "a/b/d/.claude.json"}) {
            const QString path = home.filePath(file);
            QDir().mkpath(QFileInfo(path).path());
            QFile made(path);
            QVERIFY(made.open(QIODevice::WriteOnly));
        }
        QStringList found;
        for (const Logins::Login &login : Logins::scan(home.path(), "~/a/b/c, ~/.claude, relative, ~/nowhere", ""))
            found.append(login.agent + u' ' + Logins::label(login));
        QCOMPARE(found, (QStringList{"claude c", "claude work", "claude me", "codex work"}));

        const QByteArray script = Logins::script("~/it's", "");
        QVERIFY(script.contains("listed claude .claude.json '~/it'\\''s'\n"));
        QCOMPARE(Logins::parse("claude\t/h/.claude-x\nclaude\t/h/.claude-x\n\ncodex\t/h/y\n").size(), 2);
        QVERIFY(Usage::claudeScript(false, "/h/a b").startsWith("CLAUDE_CONFIG_DIR='/h/a b'; export CLAUDE_CONFIG_DIR\n"));
        QVERIFY(Usage::codexCommand("/h/y").startsWith("CODEX_HOME='/h/y'; export CODEX_HOME\n"));
        QVERIFY(!Usage::claudeScript(false).contains("export"));
    }

    void hooksForTheOtherAgents()
    {
        using namespace HookSetup;
        const QString program = localProgram("C:\\a b\\stack-nudge-hook.exe");
        const QByteArray gemini = R"({"theme":"x","hooks":{"AfterAgent":[{"hooks":[{"type":"command","command":"say done"}]}]}})";
        const QByteArray with = connected(gemini, "gemini", program);
        QCOMPARE(state(with, "gemini", program), State::Connected);
        const QJsonValue added = QJsonDocument::fromJson(with)["hooks"]["AfterAgent"][1]["hooks"][0];
        QCOMPARE(added["timeout"].toInt(), 30'000);
        QCOMPARE(added["command"].toString(), QString("& \"C:/a b/stack-nudge-hook.exe\" gemini stop"));
        QCOMPARE(connected(with, "gemini", program), with);
        QCOMPARE(QJsonDocument::fromJson(disconnected(with, "gemini")), QJsonDocument::fromJson(gemini));

        const QByteArray cursor = R"({"version":1,"hooks":{"stop":[{"command":"say done"}]}})";
        const QByteArray flat = connected(cursor, "cursor", program);
        QCOMPARE(state(flat, "cursor", program), State::Connected);
        QCOMPARE(QJsonDocument::fromJson(flat)["hooks"]["stop"][1]["command"].toString(),
                 QString("\"C:/a b/stack-nudge-hook.exe\" cursor stop"));
        QCOMPARE(QJsonDocument::fromJson(disconnected(flat, "cursor")), QJsonDocument::fromJson(cursor));

        QCOMPARE(state({}, "pi", program), State::Missing);
        const QByteArray extension = connected({}, "pi", program);
        QVERIFY(extension.contains("[\"\\\"C:/a b/stack-nudge-hook.exe\\\" pi stop\"]"));
        QCOMPARE(state(extension, "pi", program), State::Connected);
        QCOMPARE(state(extension, "pi", wslProgram("/mnt/c/x/stack-nudge-hook.exe")), State::Outdated);
        QCOMPARE(state("export default 1", "pi", program), State::Unreadable);
        QVERIFY(connected("export default 1", "pi", program).isEmpty());
    }

    void settingsChangeOnlyWhenAsked()
    {
        Config config;
        SettingsModel settings(config);
        QSignalSpy triggered(&settings, &SettingsModel::triggered);
        settings.activate();        // the sidebar has the keyboard
        QVERIFY(settings.flag("STACKNUDGE_BANNER"));
        settings.enter();
        settings.activate();
        QVERIFY(!settings.flag("STACKNUDGE_BANNER"));
        settings.moveRow(3);
        settings.step(1);
        QCOMPARE(settings.choice("STACKNUDGE_MUTE_DURATION_MIN"), 30);
        settings.activate();
        settings.step(1);
        settings.step(1);
        settings.step(1);
        QCOMPARE(settings.choice("STACKNUDGE_MUTE_DURATION_MIN"), 120);
        settings.moveRow(1);        // settles it
        settings.step(-1);
        QVERIFY(!settings.isPicking());
        QCOMPARE(triggered.count(), 0);
        // Clearing the history takes two presses in a row.
        settings.setCategory(int(settings.categories().indexOf("Events")));
        settings.moveRow(2);
        settings.activate();
        settings.moveRow(-1);
        settings.moveRow(1);
        settings.activate();
        QCOMPARE(triggered.count(), 0);
        settings.activate();
        QCOMPARE(triggered.count(), 1);
    }

    void tokensAreCountedOncePerRequest()
    {
        const QByteArray claude =
            R"({"type":"assistant","timestamp":"2026-07-01T10:02:00.000Z","requestId":"r1","message":{"usage":{"input_tokens":5,"output_tokens":10,"cache_read_input_tokens":900,"cache_creation_input_tokens":30}}})" "\n"
            R"({"type":"assistant","timestamp":"2026-07-01T10:02:05.000Z","requestId":"r1","message":{"usage":{"input_tokens":5,"output_tokens":70,"cache_read_input_tokens":900,"cache_creation_input_tokens":30}}})" "\n"
            R"({"type":"user","timestamp":"2026-07-01T10:03:00.000Z","message":{"content":"\"usage\""}})" "\n{cut";
        const auto turns = UsageHistory::collapse(UsageHistory::parseClaude(claude));
        QCOMPARE(turns.size(), 1);
        QCOMPARE(turns[0].output, 70);
        // The script's lines say the same.
        const auto scanned = UsageHistory::parseScan("C\t2026-07-01T10:02:00.000Z\tr1\t5\t10\t900\t30\n"
                                                     "C\t2026-07-01T10:02:05.000Z\tr1\t5\t70\t900\t30\n"
                                                     "X\t2026-07-01T10:02:05.000Z\t\t7\t8\t9\t0\njunk\n");
        QCOMPARE(UsageHistory::collapse(scanned.claude)[0].output, 70);
        QCOMPARE(scanned.codex.size(), 1);

        const QByteArray count = R"({"timestamp":"2026-07-01T10:00:00.000Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":150},"last_token_usage":{"input_tokens":100,"cached_input_tokens":60,"output_tokens":50,"reasoning_output_tokens":20,"total_tokens":150}}}})" "\n";
        const auto codex = UsageHistory::parseCodex(count + count);
        QCOMPARE(codex.size(), 1);
        qint64 total = -1;
        QCOMPARE(UsageHistory::parseCodex(count, &total).size(), 1);
        QCOMPARE(UsageHistory::parseCodex(count, &total).size(), 0);
        QCOMPARE(codex[0].input, 40);
        QCOMPARE(codex[0].output, 50);

        using Metric = UsageHistory::Metric;
        const QDateTime now = QDateTime::fromString("2026-07-01T10:12:00Z", Qt::ISODate);
        const auto bars = UsageHistory::bars(turns, Metric::WithoutCacheReads, 6, now);
        QCOMPARE(bars.size(), 72);
        QCOMPARE(bars[69].value, 105);
        QCOMPARE(bars[71].value, 0);
        QCOMPARE(UsageHistory::bars(turns, Metric::InputAndCache, 6, now)[69].value, 935);
        QCOMPARE(UsageHistory::bars(turns, Metric::Turns, 6, now.addDays(1))[69].value, 0);
        QCOMPARE(UsageHistory::countLabel(1'240), QString("1.2K"));
        QCOMPARE(UsageHistory::countLabel(999'960), QString("1.0M"));
    }

    void antigravityUsage()
    {
        const QDateTime now = QDateTime::fromString("2027-01-02T11:25:22Z", Qt::ISODate);
        const QByteArray answer = R"({"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
            {"name":"Gemini Models","buckets":[
                {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.78,"reset_time":"2027-01-09T11:25:22Z"},
                {"id":"gemini-5h","window":"5h","remaining_fraction":0.9,"reset_time":"2027-01-02T16:25:22Z"}]},
            {"name":"Claude and GPT models","buckets":[
                {"id":"3p-weekly","window":"weekly","remaining_fraction":1},
                {"id":"3p-5h","window":"5h","remaining_fraction":0.25}]}]}}})";
        const auto reading = Usage::parseAgy(answer, now);
        QVERIFY(reading);
        QCOMPARE(reading->tiers.size(), 4);
        // The shortest first, then the fullest.
        QCOMPARE(reading->tiers[0].name, QStringLiteral("Claude and GPT \u00B7 current session"));
        QCOMPARE(reading->tiers[0].used, 75.0);
        QVERIFY(!reading->tiers[0].resetsAt.isValid());
        QCOMPARE(reading->tiers[1].name, QStringLiteral("Gemini \u00B7 current session"));
        QCOMPARE(reading->tiers[1].resetsAt, now.addSecs(5 * 3600));
        QCOMPARE(qRound(reading->tiers[2].used), 22);
        QCOMPARE(Usage::title(*reading), QString("Antigravity"));
        QVERIFY(!Usage::parseAgy("", now));
        QVERIFY(!Usage::parseAgy("Error: Please sign in", now));
        QVERIFY(!Usage::parseAgy(R"({"status":"ERROR"})", now));
        QVERIFY(Usage::agyHasUsage("Available subcommands:\n  update  Update CLI\n  usage           Show account quota usage\n"));
        QVERIFY(!Usage::agyHasUsage("Usage of agy:\n  update          Update CLI\n"));
        // pi and agy come after the others, whatever order they answer in.
        const auto sorted = Usage::distinct({*reading, {"claude", {}, {}, {}, {}, {}, {}, now}});
        QCOMPARE(sorted[0].agent, QString("claude"));
    }

    static QByteArray piTurn(const char *id, const char *at, const char *model, const char *provider, const char *usage)
    {
        // A tool's input can have a model of its own.
        return QByteArray(R"({"type":"message","id":")") + id + R"(","timestamp":")" + at
            + R"(","message":{"role":"assistant","content":[{"type":"toolCall","arguments":{"model":"other","provider":"none"}}],"provider":")"
            + provider + R"(","model":")" + model + R"(","usage":)" + usage + R"(,"stopReason":"stop","timestamp":1798889100598}})" "\n";
    }

    static QByteArray piTranscript()
    {
        return R"({"type":"session","version":3,"id":"s","timestamp":"2027-01-02T09:00:00.000Z","cwd":"/src"})" "\n"
            R"({"type":"message","id":"u","timestamp":"2027-01-02T09:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"\"usage\":{"}]}})" "\n"
            + piTurn("a", "2027-01-02T09:00:01.000Z", "gpt", "openai", R"({"input":484,"output":50,"cacheRead":1000,"cacheWrite":6,"reasoning":20,"totalTokens":1540,"cost":{"input":0.1,"total":0.0012}})")
            + piTurn("b", "2027-01-02T10:00:00.000Z", "qwen", "ollama", R"({"input":100,"output":10,"cacheRead":0,"cacheWrite":0,"reasoning":5,"totalTokens":115,"cost":{"input":0,"total":0}})");
    }

    void piTokens()
    {
        const auto turns = UsageHistory::parsePi(piTranscript());
        QCOMPARE(turns.size(), 2);
        QCOMPARE(turns[0].model, QString("gpt"));
        QCOMPARE(turns[0].output, 50);      // reasoning is in there already
        QCOMPARE(turns[0].withoutCacheReads(), 540);
        QVERIFY(!turns[0].isFree);
        QCOMPARE(turns[1].output, 15);      // and here it isn't
        QVERIFY(turns[1].isFree);
#ifdef Q_OS_UNIX
        // The script has to say the same, whichever awk runs it.
        QTemporaryDir home;
        QVERIFY(QDir(home.path()).mkpath(".pi/agent/sessions/--src--"));
        QFile file(home.filePath(".pi/agent/sessions/--src--/one.jsonl"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(piTranscript());
        file.close();
        QProcess shell;
        auto environment = QProcessEnvironment::systemEnvironment();
        environment.insert("HOME", home.path());
        shell.setProcessEnvironment(environment);
        shell.start("/bin/sh", {"-c", QString::fromUtf8(UsageHistory::piScript(8))});
        QVERIFY(shell.waitForFinished());
        const auto scanned = UsageHistory::parseScan(shell.readAllStandardOutput()).pi;
        QCOMPARE(scanned.size(), turns.size());
        for (qsizetype i = 0; i < turns.size(); ++i) {
            const auto fields = [](const TokenTurn &turn) {
                return std::tuple(turn.at, turn.id, turn.input, turn.output, turn.cacheRead, turn.cacheWrite, turn.model, turn.provider, turn.isFree);
            };
            QVERIFY(fields(scanned[i]) == fields(turns[i]));
        }
#endif
    }

    void piBudget()
    {
        // A Saturday.
        const QDateTime now(QDate(2027, 1, 2), QTime(12, 0));
        const auto turn = [&now](int hoursAgo, qint64 tokens, const char *model, const char *provider, bool isFree) {
            TokenTurn one{now.addSecs(-3600 * hoursAgo), {}, tokens, 0, 1'000'000, 0};
            one.model = model;
            one.provider = provider;
            one.isFree = isFree;
            return one;
        };
        const QList<TokenTurn> turns{turn(1, 1500, "gpt", "openai", false), turn(30, 500, "gpt", "openai", false),
                                     turn(2, 400, "qwen", "ollama", true), turn(24 * 7, 9000, "gpt", "openai", false)};
        const auto reading = Usage::piReading(turns, {1000, 800}, now, Qt::Monday);
        QVERIFY(reading);
        QCOMPARE(reading->tiers.size(), 4);
        QCOMPARE(reading->tiers[0].name, QStringLiteral("gpt \u00B7 today"));
        QCOMPARE(reading->tiers[0].used, 150.0);
        QCOMPARE(reading->tiers[0].detail, QString("1.5K of 1.0K tokens"));
        QCOMPARE(reading->tiers[0].resetsAt, QDate(2027, 1, 3).startOfDay());
        QCOMPARE(reading->tiers[1].used, 50.0);
        QCOMPARE(qRound(reading->tiers[2].used), 29);
        QCOMPARE(reading->tiers[2].resetsAt, QDate(2027, 1, 4).startOfDay());
        // A week that starts today has nothing from yesterday.
        QCOMPARE(qRound(Usage::piReading(turns, {1000, 0}, now, Qt::Saturday)->tiers[1].used), 21);
        QVERIFY(!Usage::piReading(turns, {}, now, Qt::Monday));
        // The provider only when there are two of them.
        const auto two = Usage::piReading({turn(1, 5, "gpt", "openai", false), turn(1, 9, "gpt", "azure", false)}, {1000, 0}, now, Qt::Monday);
        QCOMPARE(two->tiers[0].name, QStringLiteral("gpt (azure) \u00B7 today"));
    }

    void sessionsToResume()
    {
        const QString a = "11111111-2222-3333-4444-555555555555";
        const QString b = "11111111-2222-3333-4444-666666666666";
        const QByteArray head = R"({"type":"user","cwd":"/src/app","message":{"content":"<command-name>x"}})" "\x1f"
                                R"({"type":"user","cwd":"/src/app","message":{"content":[{"type":"text","text":"fix  the\nlogin"}]}})" "\x1f";
        const QByteArray output = "F\t1000\t" + a.toLatin1() + "\nH\t" + head + "\nT\t\n"
            "F\t2000\t" + b.toLatin1() + "\nH\t" + head + "\nT\t" R"({"type":"ai-title","aiTitle":"Old"})" "\x1f"
            R"({"type":"ai-title","aiTitle":"Login"})" "\n"
            "F\t3000\t--help\nH\t" + head + "\nT\t\n"
            "F\t3000\t" + a.toLatin1() + "\nH\t" R"({"type":"user","cwd":"/x","entrypoint":"sdk-cli"})" "\nT\t\n";
        const auto sessions = SessionLaunch::parseRecent(output, "Ubuntu");
        QCOMPARE(sessions.size(), 2);
        QCOMPARE(sessions[0].title, QString("fix the login"));
        QCOMPARE(sessions[1].title, QString("Login"));
        QCOMPARE(SessionLaunch::offer(sessions, {}, 15)[0].id, b);
        QCOMPARE(SessionLaunch::offer(sessions, {b}, 15).size(), 1);

        QVERIFY(SessionLaunch::terminalArguments("Ubuntu", "/src/a;b", a).contains("/src/a\\;b"));
        QVERIFY(SessionLaunch::terminalArguments("Ubuntu", "/src", a).last().contains("claude --resume " + a));
        // Windows Terminal would take one for the end of the command.
        QVERIFY(!SessionLaunch::terminalArguments("Ubuntu", "/src", a).last().contains(';'));
        QCOMPARE(SessionLaunch::terminalArguments({}, "C:\\src").last(), QString("claude"));
        QVERIFY(SessionLaunch::reposScript("/it's").startsWith("root='/it'\\''s'"));
    }

    void contextAlertsOncePerFill()
    {
        ContextAlerts alerts;
        QVERIFY(!alerts.crossed("s", 90'000, 100'000));
        QVERIFY(alerts.crossed("s", 110'000, 100'000));
        QVERIFY(!alerts.crossed("s", 130'000, 100'000));
        QVERIFY(!alerts.crossed("s", 125'000, 100'000));
        QVERIFY(!alerts.crossed("s", 20'000, 100'000));
        QVERIFY(alerts.crossed("s", 101'000, 100'000));
        QVERIFY(!alerts.crossed("t", 900'000, 0));
        QVERIFY(!alerts.crossed({}, 900'000, 1000));
    }

    void stalledSessions()
    {
        const QDateTime now = QDateTime::currentDateTime();
        AgentSession session{1, {}, "claude", "/src"};
        session.status = "busy";
        session.lastActivity = now.addSecs(-25 * 60);
        QVERIFY(session.isStalled(now, 20));
        QVERIFY(!session.isStalled(now, 30));
        QVERIFY(!session.isStalled(now, 0));
        session.status = "idle";
        QVERIFY(!session.isStalled(now, 20));
    }

    void codexContextComesFromItsRollout()
    {
        // npm's node, then the program it starts, which has the file open.
        const auto sessions = AgentSessions::parseScan(
            "H\t/home/me\nP\t10\t/dev/pts/1\t/src\tnode\x1f/usr/bin/codex\nP\t11\t/dev/pts/1\t/src\t/opt/codex\n"
            "R\t11\t11111111-2222-3333-4444-555555555555\t"
            R"({"type":"turn_context","payload":{"model":"gpt-5"}})" "\x1f"
            R"({"payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":5000,"reasoning_output_tokens":1000}}}})" "\x1f\n", "Ubuntu");
        QCOMPARE(sessions.size(), 1);
        QCOMPARE(sessions[0].pid, 10);
        QCOMPARE(sessions[0].contextTokens, 4000);
        QCOMPARE(sessions[0].model, QString("gpt-5"));
        QCOMPARE(sessions[0].sessionId, QString("11111111-2222-3333-4444-555555555555"));
    }

    void menuAndGraphKeys()
    {
        using Keys::Action;
        QCOMPARE(Keys::global(Qt::Key_Escape, {}, {false, false, false, true}), Action::CancelField);
        QCOMPARE(Keys::menu(Qt::Key_Return, {}, false), Action::Primary);
        QCOMPARE(Keys::menu(Qt::Key_Return, {}, true), Action::Swallow);
        QCOMPARE(Keys::menu(Qt::Key_Backspace, Qt::ControlModifier, false), Action::Swallow);
        QCOMPARE(Keys::usage(Qt::Key_Left, {}, false, false), Action::Swallow);
        QCOMPARE(Keys::usage(Qt::Key_Left, {}, false, true), Action::StepBack);
        QCOMPARE(Keys::usage(Qt::Key_W, {}, false, false), Action::Swallow);
        QCOMPARE(Keys::usage(Qt::Key_W, {}, false, true), Action::CycleWindow);
        QCOMPARE(Keys::sessions(Qt::Key_O, {}, true), Action::Swallow);
    }

    void tickets()
    {
        QCOMPARE(Outcomes::ticketFor("eng-75/fix"), QString("ENG-75"));
        QCOMPARE(Outcomes::ticketFor("fix/ENG-9-login"), QString("ENG-9"));
        QCOMPARE(Outcomes::ticketFor("fix/utf-8"), QString());
        QCOMPARE(Outcomes::ticketFor("wip", "fix(ENG-3): x"), QString("ENG-3"));
    }

    void ledgerAddsUpWork()
    {
        QTemporaryDir dir;
        const QString path = dir.filePath("handoffs.jsonl");
        const QDateTime now = QDateTime::currentDateTime();
        Handoff h;
        h.sessionId = "s";
        h.agent = "claude";
        h.repo = "/src";
        h.branch = "b";
        h.model = "opus";
        h.updatedAt = now;
        {
            HandoffLedger ledger(path);
            ledger.record(h, 50'000);
            h.model.clear();
            ledger.record(h, 80'000);
            ledger.record(h, 75'000);   // noise
            ledger.record(h, 10'000);   // compacted
            ledger.record(h, 15'000);
            h.branch = "c";
            h.updatedAt = now.addDays(-91);
            ledger.record(h, 1);
        }
        const HandoffLedger ledger(path, now);
        QCOMPARE(ledger.all().size(), 1);
        QCOMPARE(ledger.all()[0].tokens, 85'000);
        QCOMPARE(ledger.all()[0].model, QString("opus"));
        QCOMPARE(ledger.all()[0].branch, QString("b"));
    }

    void summaryCountsWhatShipped()
    {
        const QDateTime now = QDateTime::currentDateTime();
        const auto work = [&now](const QString &branch, qint64 tokens, int daysAgo) {
            Handoff h;
            h.sessionId = branch;
            h.agent = "claude";
            h.repo = "/src/app";
            h.branch = branch;
            h.tokens = tokens;
            h.updatedAt = now.addDays(-daysAgo);
            return h;
        };
        const QList<Handoff> all{work("eng-1/a", 100, 0), work("eng-1/b", 300, 1), work("old", 600, 20)};
        Outcomes::State state;
        state.status = {{all[0].branchKey(), Outcomes::Status::Committed}, {all[2].branchKey(), Outcomes::Status::Committed}};
        // Squash merged: git can't tell, GitHub can.
        state.pulls = {{all[1].branchKey(), {5, "https://github.com/o/r/pull/5", PullRequest::State::Merged}}};
        const auto week = Outcomes::summarize(all, state, 7, now);
        QCOMPARE(week.tokens, 400);
        QCOMPARE(week.byBucket[0], 300);
        QCOMPARE(week.byBucket[1], 100);
        QCOMPARE(week.tickets, 1);
        QCOMPARE(week.top[0].status, Outcomes::Status::Merged);
        QCOMPARE(Outcomes::summarize(all, state, 30, now).byBucket[2], 600);
        const auto groups = Outcomes::groups(all);
        QCOMPARE(groups.size(), 2);
        QCOMPARE(groups[0].label, QString("ENG-1"));
        QCOMPARE(groups[0].branches.size(), 2);
        QVERIFY(!groups[0].isShipped(state));
    }

    void pullRequests()
    {
        const auto pulls = Outcomes::parsePullRequests(
            R"({"data":{"repository":{"b0":{"nodes":[]},"b1":{"nodes":[{"number":7,"url":"https://github.com/o/r/pull/7","state":"OPEN","isDraft":true,"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}}]}}}})",
            {"x", "y"});
        QCOMPARE(pulls.size(), 1);
        QVERIFY(pulls["y"].draft);
        QCOMPARE(pulls["y"].checks, PullRequest::Checks::Failing);
        QVERIFY(Outcomes::parsePullRequests("nope", {"x"}).isEmpty());
        QVERIFY(Outcomes::pullRequestScript("o/r", {"a\"b"}).contains("\"b0\":\"a\\\"b\""));
    }

    // The scripts themselves, against a real repo.
    void gitHubChanges()
    {
        using namespace GitHubFeed;
        const QDateTime now = QDateTime::fromString("2027-01-01T12:00:00Z", Qt::ISODate);
        const auto response = [](const QByteArray &decision, const QByteArray &checks, const QByteArray &head, const QByteArray &comments) {
            return QByteArray(R"({"data":{"viewer":{"login":"me"},"mine":{"nodes":[{},{"number":7,"title":"Add it","url":"https://github.com/o/app/pull/7",
                "isDraft":false,"reviewDecision":)") + decision + R"(,"mergeable":"MERGEABLE","repository":{"nameWithOwner":"o/app"},
                "commits":{"nodes":[{"commit":{"oid":")" + head + R"(","statusCheckRollup":{"state":")" + checks + R"("}}}]},
                "reviewThreads":{"nodes":[]},"reviews":{"nodes":[]},"comments":{"nodes":[)" + comments + R"(]}}]},
                "requested":{"nodes":[{"number":9,"title":"Theirs","url":"https://github.com/o/api/pull/9","author":{"login":"ann"},
                "repository":{"nameWithOwner":"o/api"},"viewerLatestReview":{"submittedAt":"2026-12-30T00:00:00Z"},
                "reviewRequests":{"nodes":[{"requestedReviewer":{"__typename":"User","login":"me"}}]},
                "timelineItems":{"nodes":[{"createdAt":"2026-12-31T00:00:00Z","actor":{"login":"bob"},"requestedReviewer":{"login":"me"}}]}},
                {"number":10,"title":"Team's","url":"https://github.com/o/api/pull/10","author":null,"repository":{"nameWithOwner":"o/api"},
                "reviewRequests":{"nodes":[{"requestedReviewer":{"__typename":"Team","name":"Core"}}]}}]}}})";
        };
        const QByteArray comment = R"({"id":"c1","author":{"login":"ann","__typename":"User"},"body":"Nice\n one","url":"https://github.com/o/app/pull/7#c1"},
            {"id":"c2","author":{"login":"me"},"body":"Thanks","url":""},{"id":"c3","author":{"login":"linear-code","__typename":"Bot"},"body":"x","url":""})";
        const auto titles = [](const Changes &changes) {
            QStringList all;
            for (const NudgeEvent &event : changes.events)
                all.append(event.title);
            return all;
        };
        const auto parse = [](const QByteArray &answer) {
            Snapshot snapshot;
            return addAnswer(answer, snapshot) ? std::optional(snapshot) : std::nullopt;
        };
        QVERIFY(!parse({}));
        QVERIFY(!parse(R"({"data":{"viewer":{"login":"me"},"mine":null}})"));
        // A page on: where to go next, and nothing twice.
        Snapshot pages;
        const QByteArray page = R"({"data":{"viewer":{"login":"me"},"mine":{"pageInfo":{"hasNextPage":true,"endCursor":"x"},"nodes":[{"url":"u"}]}}})";
        QCOMPARE(addAnswer(page, pages), QString("x"));
        addAnswer(page, pages);
        QCOMPARE(pages.mine.size(), 1);

        // The first look announces nothing.
        const auto first = parse(response("null", "PENDING", "a", {}));
        QVERIFY(first);
        QCOMPARE(first->mine.size(), 1);
        Changes changes = diff(*first, std::nullopt, now);
        QCOMPARE(titles(changes), QStringList());
        // Its state survives being saved.
        const auto saved = State::parse(changes.state.toJson());
        QVERIFY(saved);
        changes = diff(*parse(response("null", "FAILURE", "a", comment)), saved, now);
        QCOMPARE(titles(changes), (QStringList{"ann commented on app#7", "CI failing on app#7"}));
        QCOMPARE(changes.events[0].message, QString("Nice one"));
        QCOMPARE(changes.events[0].chip(), QString("GitHub \u00B7 app#7"));
        QCOMPARE(changes.events[1].severity, NudgeEvent::Severity::Alert);
        // A fix runs, passes and is approved: pending says nothing, ready says it all.
        changes = diff(*parse(response("null", "PENDING", "b", comment)), changes.state, now);
        QCOMPARE(titles(changes), QStringList());
        changes = diff(*parse(response("\"APPROVED\"", "SUCCESS", "b", comment)), changes.state, now);
        QCOMPARE(titles(changes), (QStringList{"app#7 approved", "CI passing again on app#7", "app#7 is ready to merge"}));
        changes = diff(*parse(response("\"APPROVED\"", "SUCCESS", "b", comment)), changes.state, now);
        QCOMPARE(titles(changes), QStringList());
        changes = diff(*parse(response("\"APPROVED\"", "SUCCESS", "c", comment)), changes.state, now);
        QCOMPARE(titles(changes), (QStringList{"Checks passed on app#7"}));

        // Asked by name, and again after a review; a team's request is silent.
        changes = diff(*first, State(), now);
        QCOMPARE(titles(changes), (QStringList{"bob asked for your review again on api#9"}));
        const QList<Row> all = rows(*first, true, now);
        QCOMPARE(all.size(), 3);
        QCOMPARE(all[1].chips[1].text, QString("asked again by bob"));
        QCOMPARE(all[2].chips[1].text, QString("team: Core"));
        QCOMPARE(rows(*first, false, now).size(), 2);
    }

    void feedEventsInTheQueue()
    {
        const auto feed = [](const QString &title, const QString &key, const QString &tag = "ci") {
            NudgeEvent e;
            e.source = "github";
            e.agent = "GitHub";
            e.title = title;
            e.message = title;
            e.key = key;
            e.tag = tag;
            e.repo = "o/app";
            e.pull = 7;
            e.timestamp = QDateTime::currentDateTime();
            return e;
        };
        QTemporaryDir dir;
        const QString path = dir.filePath("events.jsonl");
        EventLog log(path);
        EventStore store;
        connect(&store, &EventStore::feedRead, &log, &EventLog::markRead);
        connect(&store, &EventStore::feedRemoved, &log, &EventLog::markRemoved);
        const auto add = [&](const NudgeEvent &e) { store.append(e); log.append(EventRecord::from(e)); };

        const NudgeEvent prompt = event("rm", "s", NudgeEvent::Kind::Permission);
        store.append(prompt);
        add(feed("failing", "ci:7"));
        QCOMPARE(store.selected()->id, prompt.id);
        // The same key replaces; comments on one pull request share a row.
        add(feed("passing", "ci:7"));
        QCOMPARE(store.count(), 2);
        QCOMPARE(store.events()[0].title, QString("passing"));
        add(feed("first", {}, "review"));
        add(feed("second", {}, "review"));
        QCOMPARE(store.count(), 3);
        QCOMPARE(store.events()[0].title, QString("2 new comments on app#7"));
        QCOMPARE(store.events()[0].members[1].title, QString("first"));
        add(feed("approved", "decision:7", "review"));
        QCOMPARE(store.count(), 4);
        store.setRead(store.events()[0].id, true);
        const NudgeEvent gone = feed("gone", "x");
        add(gone);
        store.remove(gone.id);

        // After a restart, what was still there comes back as it was.
        EventLog reloaded(path);
        EventStore later;
        later.restoreFeed(reloaded.records(), QDateTime::currentDateTime());
        QCOMPARE(later.count(), 3);
        QCOMPARE(later.events()[0].title, QString("approved"));
        QVERIFY(later.events()[0].isRead);
        QVERIFY(!later.events()[1].isRead);

        for (int i = 0; i < 60; ++i)
            store.append(feed(QString::number(i), QString::number(i)));
        QCOMPARE(store.feedCount(), EventStore::maxPerFeed);
        QVERIFY(store.find(prompt.id));
        store.clearFeed();
        QCOMPARE(store.count(), 1);
    }

    void feedEventsFromAScript()
    {
        const auto e = NudgeEvent::parse(R"({"agent":"bot","event":"permission","title":"Deployed","message":"api","source":"script",
            "has_action_button":true,"severity":"action","url":"file:///c:/windows/system32/calc.exe","repo":"o/api"})");
        QVERIFY(e && e->isFeed());
        // Never a prompt, and never a link that isn't a web page.
        QVERIFY(!e->isBlocking && e->isReadable());
        QCOMPARE(e->url, QString());
        QCOMPARE(e->chip(), QString("Script \u00B7 api"));
    }

    void phrasesAndTheirChanges()
    {
        const QString script = "# x\nTEMPLATES_RESPONSE=(\n  \"%s is \\\"done\\\" (really)\"\n  \"two $(rm) %s\"\n)\nTEMPLATES_NOTIFICATION=(\n  \"%s asks\"\n)\n";
        QCOMPARE(PhraseBook::parseArray("TEMPLATES_RESPONSE", script), (QStringList{"%s is \"done\" (really)", "two $(rm) %s"}));
        QCOMPARE(PhraseBook::spokenName("checkout-service_api"), QString("checkout service A P I"));
        QCOMPARE(PhraseBook::spokenName("stackone-cli"), QString("stack one C L I"));

        QTemporaryDir dir;
        const QString path = dir.filePath("phrases.user.json");
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(R"({"fr":{"response":{"custom":["salut"]}}})");
        file.close();
        PhraseBook book(path);
        book.load("en", script);
        QCOMPARE(book.entries().size(), 3);
        QVERIFY(book.add(false, " hello %s "));
        QVERIFY(!book.add(false, "hello %s"));
        QVERIFY(!book.add(false, "  "));
        QCOMPARE(book.entries()[2].phrase, QString("hello %s"));
        book.toggle(0);
        book.toggle(1);
        book.remove(0);
        QCOMPARE(book.choose(false), QString("hello %s"));
        QCOMPARE(book.choose(true), QString("%s asks"));
        // Kept, along with another language's.
        PhraseBook again(path);
        again.load("en", script);
        QCOMPARE(again.choose(false), QString("hello %s"));
        again.load("fr", {});
        QCOMPARE(again.choose(false), QString("salut"));
        again.load("en", script);
        again.remove(2);
        QCOMPARE(again.choose(false), QString());
    }

    void kokoroVoices()
    {
        QCOMPARE(KokoroVoices::label("ff_siwis"), QString("Siwis, French"));
        QCOMPARE(KokoroVoices::phraseLanguage("pm_alex"), QString("pt"));
        QVERIFY(!KokoroVoices::contains("Hazel"));
        QCOMPARE(KokoroVoices::phraseLanguage("Hazel"), QString("en"));
        for (const QString &name : KokoroVoices::names())
            QVERIFY2(KokoroVoices::label(name) != name, qPrintable(name));

        Config config = Config::parse("");
        SettingsModel settings(config);
        settings.openCategory("Voice");
        const qsizetype rows = settings.currentRows().size();
        settings.setHidden("voice-engine", true);
        QCOMPARE(settings.currentRows().size(), rows - 1);
    }

    void namedChoices()
    {
        Config config = Config::parse("STACKNUDGE_VOICE_SPEED=1.10\nSTACKNUDGE_SOUND_STOP=elsewhere\n");
        SettingsModel settings(config);
        QCOMPARE(settings.text("STACKNUDGE_VOICE_NAME"), QString());
        settings.setOptions("STACKNUDGE_VOICE_SPEED", {"1.0", "1.1", "1.2"});
        settings.setOptions("STACKNUDGE_SOUND_STOP", {"chimes", Platform::stopSound});
        QCOMPARE(settings.text("STACKNUDGE_VOICE_SPEED"), QString("1.1"));
        // Another system's sound isn't here.
        QCOMPARE(settings.text("STACKNUDGE_SOUND_STOP"), QString(Platform::stopSound));
        settings.openCategory("Voice");
        settings.moveRow(2);
        settings.step(1);
        QCOMPARE(settings.text("STACKNUDGE_VOICE_SPEED"), QString("1.1"));
        settings.activate();
        settings.step(1);
        settings.step(1);
        QCOMPARE(config.text("STACKNUDGE_VOICE_SPEED"), QString("1.2"));
        // With nothing installed there's nothing to step through.
        settings.moveRow(-1);
        settings.activate();
        settings.step(1);
        QCOMPARE(config.text("STACKNUDGE_VOICE_NAME"), QString());
    }

    void branchesInARealRepo()
    {
#ifdef Q_OS_WIN
        const QString shell = qEnvironmentVariable("ProgramFiles") + "/Git/bin/sh.exe";
#else
        const QString shell = "/bin/sh";
#endif
        if (!QFile::exists(shell))
            QSKIP("no shell");
        const auto run = [&shell](const QByteArray &script) {
            QProcess process;
            process.start(shell, {"-s"});
            process.write(script);
            process.closeWriteChannel();
            process.waitForFinished(30'000);
            return process.readAllStandardOutput();
        };
        QTemporaryDir dir;
        const QString repo = dir.filePath("it's");
        QDir().mkpath(repo);
        QByteArray setup = "cd '" + QString(repo).replace("'", "'\\''").toUtf8() + R"SH('
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
{ git init -q -b main; git remote add origin git@github.com:o/r.git
c() { echo "$1" > "$1"; git add "$1"; git commit -qm "$1"; }
c one; git checkout -qb merged; c two; git checkout -q main; git merge -q merged; c three
git checkout -qb pushed; c four; git update-ref refs/remotes/origin/pushed HEAD
git checkout -qb ahead; c five; git update-ref refs/remotes/origin/ahead HEAD~1
git checkout -qb local; c "ENG-4: six"; git checkout -qb gone main~1; git checkout -qb dirty main; } >/dev/null 2>&1
echo more >> one; echo new > seven
git rev-parse main~1; git branch -qD gone
)SH";
        const QString old = QString::fromLatin1(run(setup)).trimmed();
        const auto dirty = Outcomes::parseCapture(run(Outcomes::captureScript(repo, "claude", {})));
        QVERIFY(dirty);
        QCOMPARE(dirty->handoff.branch, QString("dirty"));
        QCOMPARE(dirty->handoff.files, 2);
        QCOMPARE(dirty->handoff.insertions, 1);

        QList<Handoff> asked;
        for (const char *branch : {"merged", "pushed", "ahead", "local", "gone", "dirty", "never"}) {
            Handoff h = dirty->handoff;
            h.branch = branch;
            h.head = h.branch == "gone" ? old : h.branch == "dirty" ? dirty->handoff.head : QString();
            asked.append(h);
        }
        const auto report = Outcomes::parseStatus(run(Outcomes::statusScript(asked)), asked);
        using Outcomes::Status;
        const QList<Status> expected{Status::Merged, Status::Pushed, Status::Committed, Status::Committed,
                                     Status::Merged, Status::NeedsReview, Status::Clean};
        for (int i = 0; i < asked.size(); ++i)
            QVERIFY2(report.byBranch.value(asked[i].branchKey()) == expected[i], qPrintable(asked[i].branch));
        QCOMPARE(report.remotes.values(), QStringList{"o/r"});
        QVERIFY(!Outcomes::parseCapture(run(Outcomes::captureScript(dir.path(), "claude", {}))));
    }

    void filterNeverHidesAPrompt()
    {
        const auto event = [](const char *kind, const char *source, const char *tag) {
            return *NudgeEvent::parse(QByteArray(R"({"agent":"x","title":"t","event":")") + kind + R"(","source":")" + source
                                      + R"(","tag":")" + tag + R"(","message":")" + tag + kind + "\"}");
        };
        EventStore store;
        store.append(event("stop", "", ""));
        store.append(event("permission", "", ""));
        store.append(event("other", "github", "review-request"));
        store.append(event("other", "github", "ci"));
        const QStringList keys = EventFilter::keysIn(store.events());
        QCOMPARE(keys, (QStringList{"agent:done", "ci", "review-request"}));
        QCOMPARE(EventFilter::labelOf("ci"), QString("CI"));
        QCOMPARE(EventFilter::labelOf("review-request"), QString("Review request"));

        store.setSelectedIndex(0);
        EventFilter filter;
        filter.toggleAll(keys);
        store.setFilter(filter);
        QCOMPARE(store.shownCount(), 1);
        QCOMPARE(store.selected()->kind, NudgeEvent::Kind::Permission);
        store.moveSelection(1);
        store.moveSelection(-5);
        QCOMPARE(store.selected()->kind, NudgeEvent::Kind::Permission);
        // Nothing showing means nothing for a key to act on, whatever arrives.
        store.remove(store.selected()->id);
        QVERIFY(!store.selected());
        NudgeEvent late = event("stop", "", "");
        late.message = "later";
        store.append(late);
        QVERIFY(!store.selected());

        filter.showOnly("agent:done", keys);
        store.setFilter(filter);
        QCOMPARE(store.selected()->message, QString("later"));
        store.moveSelection(1'000'000);
        QCOMPARE(store.selectedIndex(), store.count() - 1);
        filter.toggleAll(keys);
        QVERIFY(filter.showsAll(keys));

        using enum Keys::Action;
        QCOMPARE(Keys::events(Qt::Key_F, Qt::NoModifier, false), FocusChips);
        QCOMPARE(Keys::chips(Qt::Key_Return, Qt::ShiftModifier, false), OnlyChip);
        QCOMPARE(Keys::chips(Qt::Key_Space, Qt::NoModifier, true), Swallow);
        for (const int key : {Qt::Key_Backspace, Qt::Key_O, Qt::Key_C, Qt::Key_S})
            QCOMPARE(Keys::chips(key, Qt::NoModifier, false), Swallow);
    }

    void readsSlackSetup()
    {
        QCOMPARE(Slack::readSetup(" xoxb-123-abc\n").token, QString("xoxb-123-abc"));
        QCOMPARE(Slack::readSetup("U012ABCDEF").member, QString("U012ABCDEF"));
        const auto both = Slack::readSetup(R"({"bot_token":"xoxb-123-abc","member_id":"W012ABCDEF"})");
        QCOMPARE(both.token, QString("xoxb-123-abc"));
        QCOMPARE(both.member, QString("W012ABCDEF"));
        for (const char *other : {"", "xoxp-123-abc", "U12", "hello", "{}", "xoxb-123-abc\r\nX: y"})
            QVERIFY2(Slack::readSetup(other).isEmpty(), other);

        QVERIFY(Slack::problem(R"({"ok":true})").isEmpty());
        QVERIFY(Slack::problem(R"({"ok":false,"error":"missing_scope"})").contains("chat:write"));
        QVERIFY(!Slack::problem("<html>").isEmpty());
        const auto found = Slack::readMember(R"({"ok":true,"user":{"id":"U012ABCDEF","name":"octo","profile":{"display_name":"","real_name":"Octo Cat"}}})");
        QCOMPARE(found.name, QString("Octo Cat"));
        QVERIFY(Slack::readMember(R"({"ok":false,"error":"users_not_found"})").id.isEmpty());
    }

    void slackIsForWhenYoureAway()
    {
        NudgeEvent prompt = *NudgeEvent::parse(R"({"agent":"claude-code","event":"permission","title":"Claude Code","message":"echo <!channel> && ls","project_path":"/src/api"})");
        NudgeEvent stop = prompt;
        stop.kind = NudgeEvent::Kind::Stop;
        Slack::Rules rules{true, false, 5};
        QVERIFY(!Slack::shouldSend(prompt, false, false, rules, 299));
        QVERIFY(Slack::shouldSend(prompt, false, false, rules, 300));
        QVERIFY(Slack::shouldSend(prompt, true, false, rules, 0));
        QVERIFY(!Slack::shouldSend(prompt, true, true, rules, 300));
        QVERIFY(!Slack::shouldSend(stop, false, false, rules, 300));
        rules = {true, true, 0};
        QVERIFY(Slack::shouldSend(stop, false, false, rules, 0));
        NudgeEvent feed = stop;
        feed.source = "github";
        QVERIFY(!Slack::shouldSend(feed, false, false, rules, 0));
        rules.enabled = false;
        QVERIFY(!Slack::shouldSend(prompt, true, false, rules, 900));

        QCOMPARE(Slack::text(prompt, "api", false, false), QString("Claude Code in api needs permission"));
        QCOMPARE(Slack::text(prompt, "api", true, true),
                 QString("Claude Code in api is still waiting for permission\necho &lt;!channel&gt; &amp;&amp; ls"));
        QCOMPARE(Slack::text(stop, {}, false, false, 7), QString::fromUtf8("Claude Code finished a turn \u00B7 7 more while you were away"));
    }

    void slackFoldsFinishedTurns()
    {
        const QDateTime start = QDateTime::currentDateTime();
        const auto at = [&start](int minutes) { return start.addSecs(minutes * 60); };
        Slack::StopLimit limit;
        QCOMPARE(limit.allow(at(0)), std::optional<int>(0));
        QVERIFY(!limit.allow(at(5)));
        QVERIFY(!limit.allow(at(14)));
        QCOMPARE(limit.allow(at(15)), std::optional<int>(2));
        // A bump of the mouse starts the wait over but forgets nothing.
        QVERIFY(!limit.allow(at(16)));
        limit.seen(0, 5, at(17));
        limit.seen(300, 5, at(22));
        QCOMPARE(limit.allow(at(23)), std::optional<int>(1));
        // Being back for a while does.
        QVERIFY(!limit.allow(at(24)));
        limit.seen(0, 5, at(25));
        limit.seen(0, 5, at(30));
        QCOMPARE(limit.allow(at(40)), std::optional<int>(0));
    }

    void readsReleases()
    {
        const QByteArray base = "https://github.com/StackOneHQ/stack-nudge/releases/download/v2.17.0/stack-nudge-2.17.0-windows-x64-setup.exe";
        const auto json = [](const QByteArray &url, const QByteArray &sumUrl) {
            return R"({"tag_name":"v2.17.0","html_url":"https://github.com/StackOneHQ/stack-nudge/releases/tag/v2.17.0","assets":[
                {"name":"stack-nudge-2.17.0-macos-arm64.tar.gz","browser_download_url":"https://github.com/StackOneHQ/stack-nudge/x"},
                {"name":"stack-nudge-2.17.0-windows-x64-setup.exe","browser_download_url":")" + url + R"("},
                {"name":"stack-nudge-2.17.0-windows-x64-setup.exe.sha256","browser_download_url":")" + sumUrl + R"("}]})";
        };
        const auto release = Update::parse(json(base, base + ".sha256"));
        QVERIFY(release);
        QCOMPARE(release->version, QString("2.17.0"));
        QCOMPARE(release->installer, QUrl(QString::fromUtf8(base)));
        // Nothing to offer without its checksum, or from anywhere else.
        QVERIFY(Update::parse(json(base, ""))->installer.isEmpty());
        QVERIFY(Update::parse(json("https://example.com/setup.exe", base + ".sha256"))->installer.isEmpty());
        QVERIFY(!Update::parse(R"({"message":"rate limited"})"));
        QVERIFY(!Update::parse("<html>"));

        QVERIFY(Update::isNewer("2.17.0", "2.16.9"));
        QVERIFY(Update::isNewer("2.10.0", "2.9.0"));
        QVERIFY(!Update::isNewer("2.16.0", "2.16.0"));
        QVERIFY(!Update::isNewer("2.15.0", "2.16.0"));

        const QByteArray hash(64, 'a');
        QVERIFY(Update::matches(QByteArray(64, 'A') + "  setup.exe\r\n", "setup.exe", hash));
        QVERIFY(!Update::matches(QByteArray(64, 'b') + "  setup.exe\n", "setup.exe", hash));
        QVERIFY(!Update::matches(hash + "  other.exe\n", "setup.exe", hash));
        QVERIFY(!Update::matches("", "setup.exe", hash));
    }

    void widgetStaysOnItsScreen()
    {
        using namespace PanelPlacement;
        const QRect main(0, 0, 1920, 1040);
        const QRect left(-1920, 0, 1920, 1040);
        const QSize size(290, 54);
        QCOMPARE(screenOf({QPoint(-900, 20), size}, {main, left}, main), left);
        QCOMPARE(screenOf({QPoint(-900, 20), size}, {main}, main), main);
        QCOMPARE(nearestCorner({QPoint(100, 900), size}, main), Corner::BottomLeft);
        QCOMPARE(inCorner(Corner::TopRight, size, main), QPoint(1618, 52));
        QCOMPARE(inCorner(Corner::BottomRight, size, main), QPoint(1618, 950));
        // Above a taskbar that hides, too.
        QCOMPARE(inCorner(Corner::BottomLeft, size, main, 48), QPoint(12, 926));
        QCOMPARE(inCorner(Corner::TopLeft, size, main, 48), QPoint(12, 52));
        QCOMPARE(inside({QPoint(1900, -20), size}, main), QPoint(1618, 12));
        for (const Corner corner : {Corner::TopLeft, Corner::TopRight, Corner::BottomLeft, Corner::BottomRight})
            QCOMPARE(cornerFrom(cornerName(corner)), corner);

        UsageReading reading;
        QVERIFY(!Usage::shortAndLong(reading).first);
        reading.tiers = {{"Week", 20, {}, 7 * 86400}, {"Session", 50, {}, 5 * 3600}, {"Week, Opus", 90, {}, 7 * 86400}};
        const auto [first, next] = Usage::shortAndLong(reading);
        QCOMPARE(Usage::shortWindow(*first), QString("5h"));
        QCOMPARE(Usage::shortWindow(*next), QString("7d"));
        QCOMPARE(next->used, 20.0);
    }

    void panelOpensWhereItWasLeft()
    {
        const QRect main(0, 0, 1920, 1040);
        const QRect left(-1920, 0, 1920, 1040);
        const QSize size(620, 340);
        const QPoint centered = main.center() - QPoint(310, 170);
        const auto at = [&](std::optional<QPoint> saved, const QList<QRect> &screens) {
            return PanelPlacement::position(saved, size, screens, main);
        };
        QCOMPARE(at({}, {main}), centered);
        QCOMPARE(at(QPoint(100, 50), {main}), QPoint(100, 50));
        QCOMPARE(at(QPoint(-1000, 50), {main, left}), QPoint(-1000, 50));
        // That monitor is gone.
        QCOMPARE(at(QPoint(-1000, 50), {main}), centered);
        // Partly off an edge is fine while the header can still be grabbed.
        QCOMPARE(at(QPoint(-500, 50), {main}), QPoint(-500, 50));
        QCOMPARE(at(QPoint(-600, 50), {main}), centered);
        QCOMPARE(at(QPoint(100, 1030), {main}), centered);
        QCOMPARE(at(QPoint(100, -30), {main}), centered);
    }

    void serverAnswersAWaitingHook()
    {
        EventServer server;
        const QString name = QStringLiteral("stack-nudge-test-%1").arg(QCoreApplication::applicationPid());
        QVERIFY(server.listen(name));
        QList<NudgeEvent> received;
        connect(&server, &EventServer::received, this, [&received](const NudgeEvent &e) { received.append(e); });
        QSignalSpy gone(&server, &EventServer::hookGone);
        const QByteArray prompt =
            R"({"agent":"codex","event":"permission","title":"t","message":"m","has_action_button":true})" "\n";

        QLocalSocket answered;
        answered.connectToServer(name);
        answered.write(prompt);
        QTRY_COMPARE(received.size(), 1);
        server.reply(received[0].id, EventServer::Reply::Deny);
        QTRY_VERIFY(answered.canReadLine());
        QCOMPARE(answered.readLine(), QByteArray("deny\n"));

        QLocalSocket killed;
        killed.connectToServer(name);
        killed.write(prompt);
        QTRY_COMPARE(received.size(), 2);
        killed.abort();
        QTRY_COMPARE(gone.count(), 1);
        QCOMPARE(gone[0][0].toUuid(), received[1].id);
    }
};

QTEST_GUILESS_MAIN(TestCore)
#include "test_core.moc"
