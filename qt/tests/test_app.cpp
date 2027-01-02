// Drives the real panel, off-screen, by sending keys to its window. Settings
// live in a temporary folder and nothing is scanned or notified.

#include "panelcontroller.h"
#include "platform.h"
#include "startup.h"
#include "wsl.h"

#include <QApplication>
#include <QCryptographicHash>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QElapsedTimer>
#include <QQmlApplicationEngine>
#include <QRegularExpression>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTest>

#include <thread>

#ifdef Q_OS_MACOS
#include <util.h>
#elif defined(Q_OS_LINUX)
#include <pty.h>
#endif
#ifndef Q_OS_WIN
#include "processchain.h"
#include "tmux.h"
#include <csignal>
#include <sys/wait.h>
#include <unistd.h>
#endif
#ifdef Q_OS_LINUX
#include "desktopwindows.h"
#include "terminalfocus.h"
#endif

class TestApp : public QObject
{
    Q_OBJECT

private:
    QTemporaryDir m_home;
    std::unique_ptr<PanelController> m_panel;
    std::unique_ptr<QQmlApplicationEngine> m_engine;
    QQuickWindow *m_window = nullptr;

    void press(Qt::Key key, Qt::KeyboardModifiers modifiers = Qt::NoModifier) { QTest::keyClick(m_window, key, modifiers); }

    void type(const char *text)
    {
        for (; *text; ++text)
            QTest::keyClick(m_window, *text);
    }

    // Answers each path with what `files` has for it, and notes what was asked.
    struct WebServer
    {
        QHash<QByteArray, QByteArray> files;
        QList<QByteArray> requests;
        QTcpServer server;

        WebServer()
        {
            server.listen(QHostAddress::LocalHost);
            connect(&server, &QTcpServer::newConnection, &server, [this] {
                QTcpSocket *socket = server.nextPendingConnection();
                connect(socket, &QTcpSocket::readyRead, socket, [this, socket, request = QByteArray()]() mutable {
                    request += socket->readAll();
                    const qsizetype head = request.indexOf("\r\n\r\n");
                    static const QRegularExpression length("content-length: (\\d+)", QRegularExpression::CaseInsensitiveOption);
                    if (head < 0 || request.size() < head + 4 + length.match(QString::fromLatin1(request.left(head))).captured(1).toInt())
                        return;
                    requests.append(request);
                    const QByteArray body = files.value(requests.last().split(' ').value(1).split('?').first());
                    socket->write("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " + QByteArray::number(body.size()) + "\r\n\r\n" + body);
                    socket->disconnectFromHost();
                });
            });
        }
        QString url() const { return QString("http://127.0.0.1:%1/").arg(server.serverPort()); }
    };

    void addEvent(const QByteArray &message, bool prompt)
    {
        m_panel->store()->append(*NudgeEvent::parse(
            R"({"agent":"claude-code","title":"Claude Code","project_path":"/src/app","message":")" + message
            + R"(","event":")" + (prompt ? "permission" : "stop") + R"(","has_action_button":)" + (prompt ? "true" : "false") + "}"));
    }

private slots:
    void init()
    {
        qputenv("STACKNUDGE_HOME", m_home.path().toUtf8());
        for (const char *file : {"config", "sessions.json", "events.jsonl", "handoffs.jsonl", "github-feed.json", "phrases.user.json", "windows-state.ini", "qt-state.ini"})
            QFile::remove(m_home.filePath(file));
        m_panel = std::make_unique<PanelController>();
        m_engine = std::make_unique<QQmlApplicationEngine>();
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        m_engine->setInitialProperties({{"controller", QVariant::fromValue(m_panel.get())}});
        m_engine->loadFromModule("StackNudge", "Panel");
        QVERIFY(!m_engine->rootObjects().isEmpty());
        m_window = qobject_cast<QQuickWindow *>(m_engine->rootObjects().first());
        m_panel->setWindow(m_window);
        m_engine->loadFromModule("StackNudge", "Widget");
        QCOMPARE(m_engine->rootObjects().size(), 2);
        m_panel->setWidget(qobject_cast<QQuickWindow *>(m_engine->rootObjects().last()));

        AgentSession busy{1, "Ubuntu", "claude", "/src/app"};
        busy.sessionId = "s-1";
        busy.status = "busy";
        busy.contextTokens = 48'000;
        const AgentSession other{2, {}, "codex", "C:\\src\\infra"};
        m_panel->sessions()->update({busy, other});
        m_panel->showSample("events");
        QVERIFY(QTest::qWaitForWindowExposed(m_window));
        QCOMPARE(warnings.count(), 0);
    }

    void cleanup()
    {
        m_engine.reset();
        m_panel.reset();
    }

    void tabs()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        press(Qt::Key_Left, Qt::ControlModifier);
        QCOMPARE(m_panel->pageName(), QString("events"));
        for (const char *page : {"sessions", "usage", "outcomes", "settings", "settings"}) {
            press(Qt::Key_Right, Qt::ControlModifier);
            QCOMPARE(m_panel->pageName(), QString(page));
        }
        press(Qt::Key_2, Qt::ControlModifier);
        QCOMPARE(m_panel->pageName(), QString("sessions"));
        press(Qt::Key_Comma, Qt::ControlModifier);
        QCOMPARE(m_panel->pageName(), QString("settings"));
        press(Qt::Key_Escape);
        QVERIFY(!m_window->isVisible());
        QCOMPARE(warnings.count(), 0);
    }

    void onlyEventsAnswersAPrompt()
    {
        addEvent("first", true);
        addEvent("second", true);
        press(Qt::Key_3, Qt::ControlModifier);
        press(Qt::Key_Return);
        press(Qt::Key_Backspace);
        press(Qt::Key_1, Qt::ControlModifier);
        press(Qt::Key_H);
        press(Qt::Key_Return);
        press(Qt::Key_Left);
        QCOMPARE(m_panel->store()->count(), 2);
        press(Qt::Key_Return);
        QCOMPARE(m_panel->store()->count(), 1);
        QVERIFY(m_window->isVisible());
        press(Qt::Key_Backspace);
        QCOMPARE(m_panel->store()->count(), 0);
        QVERIFY(!m_window->isVisible());
    }

    void renamingASession()
    {
        addEvent("done", false);
        press(Qt::Key_2, Qt::ControlModifier);
        press(Qt::Key_N);
        QCOMPARE(m_panel->field(), QString("rename"));
        type("lexer m");
        QCOMPARE(m_panel->fieldText(), QString("lexer m"));
        press(Qt::Key_Return);
        QCOMPARE(m_panel->sessions()->displayName(*m_panel->sessions()->selected()), QString("lexer m"));
        QVERIFY(m_panel->field().isEmpty());

        // Cancelling keeps the name, and a held Esc doesn't go on to hide.
        press(Qt::Key_N);
        type("zzz");
        QTest::keyPress(m_window, Qt::Key_Escape);
        QKeyEvent held(QEvent::KeyPress, Qt::Key_Escape, Qt::NoModifier, {}, true);
        QCoreApplication::sendEvent(m_window, &held);
        QVERIFY(m_window->isVisible());
        QTest::keyRelease(m_window, Qt::Key_Escape);
        QCOMPARE(m_panel->sessions()->displayName(*m_panel->sessions()->selected()), QString("lexer m"));
        press(Qt::Key_M);
        QVERIFY(m_panel->sessions()->isMuted(*m_panel->sessions()->selected()));
        press(Qt::Key_Escape);
        QVERIFY(!m_window->isVisible());
    }

    void searchingTheHistory()
    {
        for (const char *message : {"alpha", "beta", "alphabet"}) {
            addEvent(message, false);
            m_panel->history()->append(EventRecord::from(*m_panel->store()->selected()));
        }
        press(Qt::Key_H);
        QCOMPARE(m_panel->pageName(), QString("history"));
        type("alpha");
        QCOMPARE(m_panel->fieldText(), QString("alpha"));
        QCOMPARE(m_panel->history()->count(), 2);
        press(Qt::Key_Down);
        QCOMPARE(m_panel->history()->selected()->message, QString("alpha"));
        press(Qt::Key_Escape);
        QCOMPARE(m_panel->history()->count(), 3);
        QVERIFY(m_window->isVisible());
        press(Qt::Key_Slash);
        QCOMPARE(m_panel->field(), QString("filter"));
        press(Qt::Key_Backspace);
        QVERIFY(m_panel->field().isEmpty());
        press(Qt::Key_Left);
        QCOMPARE(m_panel->pageName(), QString("events"));
    }

    void menuOverSessions()
    {
        press(Qt::Key_2, Qt::ControlModifier);
        m_panel->showMenu("Resume", {{"a", {}, "/src/one", "One", {}}, {"b", {}, "/src/two", "Two", {}}}, {});
        press(Qt::Key_Down);
        press(Qt::Key_Down);
        QCOMPARE(m_panel->menuIndex(), 1);
        // Keys of the page behind do nothing.
        press(Qt::Key_N);
        QVERIFY(m_panel->field().isEmpty());
        press(Qt::Key_Escape);
        QVERIFY(!m_panel->isMenuOpen());
        QVERIFY(m_window->isVisible());
        m_panel->showMenu("Resume", {}, "None");
        press(Qt::Key_Return);
        QVERIFY(m_panel->isMenuOpen());
        press(Qt::Key_3, Qt::ControlModifier);
        QVERIFY(!m_panel->isMenuOpen());
        QCOMPARE(m_panel->pageName(), QString("usage"));
    }

    void updateIsCheckedBeforeItsUsed()
    {
        WebServer web;
        auto &files = web.files;
        files["/setup"] = "an installer";
        const QString host = web.url();
        const Update::Release release{"99.0.0", "stack-nudge-test-setup.exe", QUrl(host + "setup"), QUrl(host + "sum"), {}};
        Updater updater;
        QSignalSpy downloaded(&updater, &Updater::downloaded);
        QSignalSpy failed(&updater, &Updater::failed);

        files["/sum"] = QByteArray(64, '0') + "  stack-nudge-test-setup.exe\n";
        updater.download(release);
        QTRY_COMPARE(failed.count(), 1);
        QCOMPARE(downloaded.count(), 0);
        QVERIFY(updater.isAvailable());

        files["/sum"] = QCryptographicHash::hash("an installer", QCryptographicHash::Sha256).toHex() + "  stack-nudge-test-setup.exe\n";
        updater.download(release);
        QTRY_COMPARE(downloaded.count(), 1);
        QFile saved(downloaded[0][0].toString());
        QVERIFY(saved.open(QIODevice::ReadOnly));
        QCOMPARE(saved.readAll(), QByteArray("an installer"));
        saved.remove();
    }

    // Its own secret and its own Slack.
    void slackSetup()
    {
        const QString secret = "stack-nudge-slack-test";
        // On a Mac with nobody at it, asking could wait for ever.
        if (qEnvironmentVariableIsSet("STACKNUDGE_TESTS_NO_KEYCHAIN") || !SecretStore(secret).write("probe"))
            QSKIP("Nowhere to keep a secret here");
        SecretStore(secret).remove();
        WebServer web;
        web.files["/chat.postMessage"] = R"({"ok":false,"error":"channel_not_found"})";
        Config config = Config::load(m_home.filePath("config"));
        // As a setup script would leave it.
        config.set("STACKNUDGE_SLACK_BOT_TOKEN", "xoxb-111-planted");
        SettingsModel settings(config);
        SlackNotifier slack(config, settings, nullptr, secret, QUrl(web.url()));
        slack.start();
        QCOMPARE(SecretStore(secret).read(), QString("xoxb-111-planted"));
        QFile file(m_home.filePath("config"));
        QVERIFY(file.open(QIODevice::ReadOnly));
        QVERIFY(!file.readAll().contains("xoxb"));

        QSignalSpy said(&slack, &SlackNotifier::said);
        slack.paste("nonsense");
        QCOMPARE(SecretStore(secret).read(), QString("xoxb-111-planted"));
        slack.paste(R"({"bot_token":"xoxb-222-pasted","member_id":"U012ABCDEF"})");
        QCOMPARE(SecretStore(secret).read(), QString("xoxb-222-pasted"));
        said.clear();
        slack.sendTest();
        QTRY_COMPARE(said.count(), 2);
        QVERIFY(!settings.flag("STACKNUDGE_SLACK"));
        web.files["/chat.postMessage"] = R"({"ok":true})";
        slack.sendTest();
        QTRY_COMPARE(said.count(), 4);
        QVERIFY(settings.flag("STACKNUDGE_SLACK"));
        QVERIFY(web.requests.last().contains(": Bearer xoxb-222-pasted"));

        config.set("STACKNUDGE_SLACK_IDLE_MIN", "0");
        const qsizetype before = web.requests.size();
        const NudgeEvent prompt = *NudgeEvent::parse(R"({"agent":"claude-code","event":"permission","title":"Claude Code","message":"rm secret","project_path":"/src/api"})");
        slack.notify(prompt, "api", true, false);
        slack.notify(prompt, "api", false, false);
        QTRY_COMPARE(web.requests.size(), before + 1);
        QVERIFY(web.requests.last().contains("needs permission"));
        QVERIFY(!web.requests.last().contains("rm secret"));
        SecretStore(secret).remove();
        QVERIFY(SecretStore(secret).read().isEmpty());
    }

    void chipsTakeTheKeys()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        addEvent("done", false);
        press(Qt::Key_F);
        QCOMPARE(m_panel->filterIndex(), -1);   // nothing to choose between
        m_panel->store()->append(*NudgeEvent::parse(R"({"agent":"GitHub","event":"other","source":"github","tag":"ci","title":"CI","message":"Failing"})"));
        addEvent("prompt", true);
        QCOMPARE(m_panel->filterChips().size(), 3);
        press(Qt::Key_F);
        QCOMPARE(m_panel->filterIndex(), 0);
        press(Qt::Key_Return);                  // None, and not an answer
        QCOMPARE(m_panel->store()->count(), 3);
        QCOMPARE(m_panel->store()->shownCount(), 1);
        press(Qt::Key_Backspace);
        QCOMPARE(m_panel->store()->count(), 3);
        press(Qt::Key_Right);
        press(Qt::Key_Right);
        press(Qt::Key_Right);
        QCOMPARE(m_panel->filterIndex(), 2);
        press(Qt::Key_Return, Qt::ShiftModifier);
        QCOMPARE(m_panel->store()->shownCount(), 2);
        press(Qt::Key_Down);
        QCOMPARE(m_panel->filterIndex(), -1);
        press(Qt::Key_F);
        press(Qt::Key_2, Qt::ControlModifier);
        press(Qt::Key_1, Qt::ControlModifier);
        QCOMPARE(m_panel->filterIndex(), -1);
        QCOMPARE(warnings.count(), 0);
    }

    // A folder with a stand-in for the engine, and whether it has its voices.
    static void installEngine(const QString &folder, const QByteArray &replies, bool model)
    {
        QDir().mkpath(folder + "/models");
        qputenv("STACKVOX_CACHE_DIR", (folder + "/models").toUtf8());
        QFile::copy(QCoreApplication::applicationFilePath(), folder + "/stackvox-engine" + QLatin1String(Platform::exeSuffix));
        writeTo(folder + "/replies", replies);
        for (const char *file : {"/models/kokoro-v1.0.onnx", "/models/voices-v1.0.bin"}) {
            if (model)
                writeTo(folder + file, "x");
        }
    }
    static void writeTo(const QString &path, const QByteArray &text)
    {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(text);
    }
    static QList<QJsonObject> requestsTo(const QString &folder)
    {
        QFile file(folder + "/requests");
        QList<QJsonObject> requests;
        if (file.open(QIODevice::ReadOnly)) {
            for (const QByteArray &line : file.readAll().trimmed().split('\n')) {
                const QJsonObject request = QJsonDocument::fromJson(line).object();
                if (request["command"] != "status")
                    requests.append(request);
            }
        }
        return requests;
    }

    void engineSpeaksInTurn()
    {
        QTemporaryDir folder;
        installEngine(folder.path(), R"({"status":{"protocol":1,"model":"ready"}})", true);
        VoiceEngine engine(folder.path());
        QSignalSpy refused(&engine, &VoiceEngine::refused);
        QVERIFY(engine.isInstalled() && engine.hasModel());
        engine.stop();                          // nothing to stop, so it isn't started
        engine.speak({"one", "ff_siwis", 1.0, false});
        engine.speak({"two", "af_aoede", 1.2, true});
        engine.stop();
        engine.speak({"three", "af_aoede", 1.0, false});
        QTRY_COMPARE(engine.state(), VoiceEngine::State::Ready);
        QTRY_COMPARE(requestsTo(folder.path()).size(), 3);
        const QList<QJsonObject> requests = requestsTo(folder.path());
        QCOMPARE(requests[0]["text"].toString(), QString("one"));
        QCOMPARE(requests[1]["command"].toString(), QString("cancel"));
        QCOMPARE(requests[2]["text"].toString(), QString("three"));
        QCOMPARE(refused.count(), 0);
    }

    void engineNeverGoesQuiet_data()
    {
        QTest::addColumn<QByteArray>("replies");
        QTest::newRow("no voices yet") << QByteArray(R"({"speak":"err: the voice model is missing","status":{"protocol":1,"model":"missing"}})");
        QTest::newRow("accepted, then it can't load") << QByteArray(R"({"status":{"protocol":1,"model":"failed","error":"bad file","failures":2}})");
        QTest::newRow("accepted, then there's nowhere to play it") << QByteArray(R"({"status":{"protocol":1,"model":"ready","failures":2}})");
        QTest::newRow("another protocol") << QByteArray(R"({"status":{"protocol":2,"model":"ready"}})");
        QTest::newRow("exits at once") << QByteArray("exit");
    }
    void engineNeverGoesQuiet()
    {
        QFETCH(QByteArray, replies);
        QTemporaryDir folder;
        installEngine(folder.path(), replies, true);
        VoiceEngine engine(folder.path());
        QSignalSpy refused(&engine, &VoiceEngine::refused);
        engine.speak({"one", "af_aoede", 1.0, false});
        engine.speak({"two", "af_aoede", 1.0, false});
        QTRY_COMPARE(refused.count(), 2);
        QCOMPARE(refused[0][0].value<VoiceEngine::Line>().text, QString("one"));
        QTest::qWait(700);
        QCOMPARE(refused.count(), 2);
    }

    void engineWaitsItsTurn()
    {
        QTemporaryDir folder;
        installEngine(folder.path(), R"({"speak":"busy","status":{"protocol":1,"model":"ready"}})", true);
        VoiceEngine engine(folder.path());
        QSignalSpy refused(&engine, &VoiceEngine::refused);
        engine.speak({"one", "af_aoede", 1.0, false});
        QTRY_VERIFY(!requestsTo(folder.path()).isEmpty());
        writeTo(folder.filePath("replies"), R"({"status":{"protocol":1,"model":"ready"}})");
        const qsizetype asked = requestsTo(folder.path()).size();
        QTRY_VERIFY(requestsTo(folder.path()).size() > asked);
        QTest::qWait(700);
        QVERIFY(requestsTo(folder.path()).size() <= asked + 2);
        QCOMPARE(refused.count(), 0);
    }

#ifndef Q_OS_WIN
    // A copy of this program called claude, in a terminal of its own.
    void findsAndEndsASession()
    {
        QTemporaryDir folder;
        const QByteArray program = folder.filePath("claude").toUtf8();
        const QByteArray work = folder.path().toUtf8();
        QVERIFY(QFile::copy(QCoreApplication::applicationFilePath(), program));
        int terminal = -1;
        const pid_t pid = forkpty(&terminal, nullptr, nullptr, nullptr);
        if (pid == 0) {
            if (chdir(work.constData()) == 0)
                execl(program.constData(), program.constData(), "--sit", nullptr);
            _exit(1);
        }
        QVERIFY(pid > 0);
        SessionScanner scanner;
        AgentSession found;
        connect(&scanner, &SessionScanner::scanned, this, [&](const QList<AgentSession> &sessions) {
            for (const AgentSession &session : sessions) {
                if (session.pid == pid)
                    found = session;
            }
        });
        QTRY_VERIFY((scanner.scan(), found.pid == pid));
        QCOMPARE(found.agent, QString("claude"));
        QCOMPARE(QFileInfo(found.path).canonicalFilePath(), QFileInfo(folder.path()).canonicalFilePath());
        QCOMPARE(found.tty, QString::fromLocal8Bit(ptsname(terminal)));
        // The tests may be running in tmux themselves.
        QCOMPARE(found.tmux, findTerminalProcesses(0).tmux);
        scanner.stop(found);
        int status = 0;
        bool ended = false;
        QTRY_VERIFY(ended = ended || waitpid(pid, &status, WNOHANG) == pid);
        QVERIFY(WIFSIGNALED(status) && WTERMSIG(status) == SIGTERM);
        ::close(terminal);
    }

    // A tmux server of its own, with one person attached to it.
    void findsAPaneInTmux()
    {
        if (QStandardPaths::findExecutable("tmux").isEmpty())
            QSKIP("tmux isn't installed");
        QTemporaryDir folder;
        const QString program = folder.filePath("claude");
        const QString socket = folder.filePath("s");
        QVERIFY(QFile::copy(QCoreApplication::applicationFilePath(), program));
        const auto tmux = [&socket](const QStringList &arguments) {
            QProcess process;
            process.start("tmux", QStringList{"-S", socket, "-f", "/dev/null"} + arguments);
            process.waitForFinished(5000);
            return QString::fromUtf8(process.readAllStandardOutput()).trimmed();
        };
        const auto stop = qScopeGuard([&tmux] { tmux({"kill-server"}); });
        tmux({"new-session", "-d", "-s", "work", "sleep 60"});
        tmux({"new-window", "-t", "work", program + " --sit"});
        tmux({"new-window", "-t", "work", "sleep 60"});
        tmux({"new-session", "-d", "-s", "other", "sleep 60"});

        SessionScanner scanner;
        AgentSession found;
        connect(&scanner, &SessionScanner::scanned, this, [&](const QList<AgentSession> &sessions) {
            for (const AgentSession &session : sessions) {
                if (session.tmux == socket)
                    found = session;
            }
        });
        QTRY_VERIFY((scanner.scan(), found.pid != 0));
        QCOMPARE(found.terminalPid, 0u);

        std::optional<Tmux::Pane> pane = Tmux::find(found.tmux, found.tty);
        QVERIFY(pane && !pane->client && !pane->isShowing);
        QVERIFY(!Tmux::find(found.tmux, "/dev/nowhere"));

        int terminal = -1;
        const QByteArray path = socket.toUtf8();
        const pid_t client = forkpty(&terminal, nullptr, nullptr, nullptr);
        if (client == 0) {
            setenv("TERM", "xterm", 1);
            unsetenv("TMUX");
            execlp("tmux", "tmux", "-S", path.constData(), "attach", "-t", "work", nullptr);
            _exit(1);
        }
        QTRY_VERIFY((pane = Tmux::find(found.tmux, found.tty)) && pane->client);
        QCOMPARE(pane->client->pid, quint32(client));
        QCOMPARE(pane->client->tty, QString::fromLocal8Bit(ptsname(terminal)));
        QVERIFY(!pane->isShowing && !pane->client->isControl && !pane->client->isElsewhere);
        Tmux::show(found.tmux, *pane);
        QVERIFY(Tmux::find(found.tmux, found.tty)->isShowing);

        // Looking at another session, it's brought back.
        tmux({"switch-client", "-c", pane->client->tty, "-t", "other"});
        pane = Tmux::find(found.tmux, found.tty);
        QVERIFY(pane && pane->client && pane->client->isElsewhere && !pane->isShowing);
        Tmux::show(found.tmux, *pane);
        QVERIFY(Tmux::find(found.tmux, found.tty)->isShowing);

        // Sessions that share its window each have a current one, and only the
        // client's counts. The pane is listed under both, in order of name.
        for (const QString &name : {"a-shared", "z-shared"}) {
            tmux({"new-session", "-d", "-s", name, "-t", "work"});
            tmux({"switch-client", "-c", pane->client->tty, "-t", name});
            tmux({"select-window", "-t", name + ":0"});
            pane = Tmux::find(found.tmux, found.tty);
            QVERIFY(pane && pane->client && !pane->client->isElsewhere && !pane->isShowing);
            Tmux::show(found.tmux, *pane);
            QVERIFY(Tmux::find(found.tmux, found.tty)->isShowing);
            QCOMPARE(tmux({"display-message", "-p", "-t", name + ":", "#{pane_id}"}), pane->id);
        }
        tmux({"kill-server"});
        ::close(terminal);
        waitpid(client, nullptr, 0);
    }

#ifdef Q_OS_LINUX
    // With real terminals, on a desktop that has nothing else on it.
    void liveTerminals_data()
    {
        QTest::addColumn<QStringList>("first");
        QTest::addColumn<QStringList>("second");
        QTest::addColumn<bool>("saysWhichTab");
        const QString socket = QString("unix:/tmp/stack-nudge-kitty-%1").arg(getpid());
        QTest::newRow("xterm") << QStringList{"xterm", "-e"} << QStringList{"xterm", "-e"} << true;
        QTest::newRow("foot") << QStringList{"foot"} << QStringList{"foot"} << true;
        QTest::newRow("konsole") << QStringList{"konsole", "--separate", "-e"} << QStringList{"konsole", "--separate", "-e"} << true;
        QTest::newRow("konsole tabs") << QStringList{"konsole", "-e"} << QStringList{"konsole", "--new-tab", "-e"} << true;
        QTest::newRow("gnome-terminal") << QStringList{"gnome-terminal", "--window", "--"} << QStringList{"gnome-terminal", "--window", "--"} << false;
        QTest::newRow("gnome-terminal tabs") << QStringList{"gnome-terminal", "--window", "--"}
                                             << QStringList{"sh", "-c", "export $(tr '\\0' '\\n' < /proc/$ALPHA/environ | grep ^GNOME_TERMINAL_);"
                                                                        " exec gnome-terminal --tab -- \"$@\"", "sh"} << false;
        QTest::newRow("kitty tabs") << QStringList{"kitty", "-o", "allow_remote_control=yes", "--listen-on", socket}
                                    << QStringList{"kitty", "@", "--to", socket, "launch", "--type=tab"} << false;
        QTest::newRow("wezterm tabs") << QStringList{"wezterm", "start", "--always-new-process", "--"}
                                      << QStringList{"sh", "-c", "export WEZTERM_UNIX_SOCKET=$(ls -t $XDG_RUNTIME_DIR/wezterm/gui-sock-* | head -n 1);"
                                                                     " exec wezterm cli spawn --pane-id 0 -- \"$@\"", "sh"} << false;
        QTest::newRow("tmux") << QStringList{"xterm", "-e", "tmux", "-f", "/dev/null", "new-session"} << QStringList{"xterm", "-e"} << true;
    }

    void liveTerminals()
    {
        if (!qEnvironmentVariableIsSet("STACKNUDGE_LIVE_DESKTOP"))
            QSKIP("STACKNUDGE_LIVE_DESKTOP isn't set");
        QFETCH(QStringList, first);
        QFETCH(QStringList, second);
        QFETCH(bool, saysWhichTab);
        if (QStandardPaths::findExecutable(first[0]).isEmpty())
            QSKIP("It isn't installed");
        if (qEnvironmentVariableIsSet("SWAYSOCK") && qstrcmp(QTest::currentDataTag(), "gnome-terminal") == 0)
            QSKIP("sway can't tell which of its windows it would have raised");

        QTemporaryDir folder;
        QVERIFY(QFile::copy(QCoreApplication::applicationFilePath(), folder.filePath("claude")));
        SessionScanner scanner;
        QHash<QString, AgentSession> found;
        connect(&scanner, &SessionScanner::scanned, this, [&](const QList<AgentSession> &sessions) {
            for (const AgentSession &session : sessions) {
                if (session.path.startsWith(folder.path()))
                    found[session.projectName()] = session;
            }
        });
        const auto start = [&](const QStringList &terminal, const QString &name) {
            QDir(folder.path()).mkdir(name);
            const QString script = QString("cd %1/%2; printf '\\033]0;%2\\007\\033]2;%2\\007'; ../claude --sit").arg(folder.path(), name);
            QProcess::startDetached(terminal[0], terminal.mid(1) + QStringList{"sh", "-c", script});
        };
        const auto stop = qScopeGuard([&found] {
            for (const AgentSession &session : std::as_const(found))
                kill(pid_t(session.pid), SIGTERM);
            QTest::qWait(700);
        });
        start(first, "alpha");
        QTRY_VERIFY_WITH_TIMEOUT((scanner.scan(), found.contains("alpha")), 10'000);
        QTest::qWait(500);
        qputenv("ALPHA", QByteArray::number(found["alpha"].pid));
        start(second, "beta");
        QTRY_VERIFY_WITH_TIMEOUT((scanner.scan(), found.contains("beta")), 10'000);
        QTest::qWait(700);

        for (const QString name : {"alpha", "beta", "alpha"}) {
            const AgentSession session = found[name];
            bool isFound = false;
            TerminalFocus::focus(session, this, [&isFound](bool is) { isFound = is; });
            QVERIFY(isFound);
            // KDE's on Wayland doesn't say what's in front, so that's for you to see.
            if (qEnvironmentVariable("STACKNUDGE_LIVE_DESKTOP") == "kwin") {
                QTest::qWait(1500);
                continue;
            }
            // tmux keeps its panes' titles to itself.
            const auto front = [] { return DesktopWindows::inFront().value_or(DesktopWindows::Window{}); };
            if (session.tmux.isEmpty())
                QTRY_VERIFY2_WITH_TIMEOUT(front().title.contains(name), qPrintable(front().title), 3000);
            for (const AgentSession &each : std::as_const(found)) {
                NudgeEvent event;
                event.terminalPid = each.terminalPid;
                event.tabPid = each.tabPid;
                event.tty = each.tty;
                event.tmux = each.tmux;
                event.projectPath = each.path;
                QTRY_COMPARE_WITH_TIMEOUT(TerminalFocus::isFocused(event), saysWhichTab && each.pid == session.pid, 2000);
            }
        }
    }
#endif

    void findsCheckouts()
    {
        QTemporaryDir root;
        for (const char *folder : {"one/.git", "two", "it's/.git"})
            QVERIFY(QDir(root.path()).mkpath(folder));
        SessionLauncher launcher;
        QStringList found;
        launcher.findRepos(root.path(), [&found](const QList<RecentSession> &repos) {
            for (const RecentSession &repo : repos)
                found.append(repo.folder.section(u'/', -1));
        });
        QTRY_COMPARE(found, QStringList({"it's", "one"}));
    }

    void startingAtLogin()
    {
        const QByteArray home = qgetenv("HOME");
        const QByteArray config = qgetenv("XDG_CONFIG_HOME");
        QTemporaryDir other;
        qputenv("HOME", other.path().toUtf8());
        qputenv("XDG_CONFIG_HOME", other.filePath(".config").toUtf8());
        QVERIFY(!Startup::isEnabled());
        Startup::setEnabled(true);
        QVERIFY(Startup::isEnabled());
        Startup::setEnabled(false);
        QVERIFY(!Startup::isEnabled());
        qputenv("HOME", home);
        config.isNull() ? qunsetenv("XDG_CONFIG_HOME") : qputenv("XDG_CONFIG_HOME", config);
    }
#endif

    // The real one, out loud.
    void liveVoices()
    {
        if (!qEnvironmentVariableIsSet("STACKNUDGE_LIVE_TEST"))
            QSKIP("Set STACKNUDGE_LIVE_TEST to hear the real engine");
        QElapsedTimer clock;
        clock.start();
        qunsetenv("STACKVOX_CACHE_DIR");
        {
            VoiceEngine engine(qEnvironmentVariable("STACKNUDGE_LIVE_VOICES", QDir::homePath() + "/.stack-nudge/voice-engine"));
            if (!engine.isInstalled() || !engine.hasModel())
                QSKIP("It isn't installed");
            QSignalSpy refused(&engine, &VoiceEngine::refused);
            engine.speak({"Hello", "nobody", 1.0, false});
            QTRY_COMPARE_WITH_TIMEOUT(refused.count(), 1, 20'000);
            qInfo("refused an unknown voice after %lld ms", clock.restart());
            engine.speak({"This one is cut off as soon as it has started, so you shouldn't hear the end of it.", "am_adam", 1.1, false});
            QTRY_COMPARE_WITH_TIMEOUT(engine.state(), VoiceEngine::State::Ready, 20'000);
            qInfo("ready after %lld ms", clock.restart());
            QTest::qWait(1500);
            engine.stop();
            engine.speak({"Stack nudge is done.", "af_aoede", 1.1, false});
            engine.speak({"stack-nudge est pr\u00EAt.", "ff_siwis", 1.1, false});
            QTest::qWait(6000);
            QCOMPARE(refused.count(), 1);
            clock.restart();
            engine.speak({" \n ", "af_aoede", 1.1, false});
            QTRY_COMPARE_WITH_TIMEOUT(refused.count(), 2, 20'000);
            qInfo("heard of a failure after %lld ms", clock.restart());
        }
        qInfo("closed in %lld ms", clock.restart());
    }

    void engineInSettings()
    {
        const auto row = [this](const char *label) {
            for (const SettingsModel::Row &each : m_panel->settings()->currentRows()) {
                if (each.label == label)
                    return each.value;
            }
            return QString("no row");
        };
        m_panel->settings()->openCategory("Voice");
        QCOMPARE(row("Stackvox voices"), QString("no row"));
        cleanup();

        const QString folder = m_home.filePath("voice-engine");
        installEngine(folder, R"({"status":{"protocol":1,"model":"downloading","received_bytes":50,"total_bytes":200}})", false);
        init();
        m_panel->settings()->openCategory("Voice");
        QCOMPARE(row("Stackvox voices"), QString("Download, 354 MB"));
        QVERIFY(!m_panel->settings()->options("STACKNUDGE_VOICE_NAME").contains("af_aoede"));
        m_panel->settings()->selectRow(3);
        m_panel->settings()->activate();
        QTRY_VERIFY(row("Stackvox voices").startsWith("25%"));
        installEngine(folder, R"({"status":{"protocol":1,"model":"ready"}})", true);
        QTRY_COMPARE(row("Stackvox voices"), QString("Installed"));
        QVERIFY(m_panel->settings()->options("STACKNUDGE_VOICE_NAME").contains("af_aoede"));
        QCOMPARE(requestsTo(folder).size(), 1);
        cleanup();
        QVERIFY(QDir(folder).removeRecursively());  // so it has exited
        init();
    }

    void accentFollowsSettings()
    {
        const QColor before = m_panel->accent();
        press(Qt::Key_Comma, Qt::ControlModifier);
        m_panel->settings()->openCategory("Appearance");
        press(Qt::Key_Space);
        press(Qt::Key_Right);
        QVERIFY(m_panel->accent() != before);
    }

    void updateMenu()
    {
        press(Qt::Key_Comma, Qt::ControlModifier);
        m_panel->offerUpdate({"99.0.0", {}, {}, {}, {}});
        QCOMPARE(m_panel->menuItems().size(), 2);
        for (const QVariant &hint : m_panel->hints())
            QVERIFY2(hint.toMap()["available"].toBool(), qPrintable(hint.toMap()["label"].toString()));
        press(Qt::Key_Down);
        press(Qt::Key_Down);
        QCOMPARE(m_panel->menuIndex(), 1);
        press(Qt::Key_Escape);
        QVERIFY(!m_panel->isMenuOpen());
        int ran = 0;
        m_panel->showActions("Do", {{"One", {}, [&ran] { ran = 1; }}, {"Two", {}, [&ran] { ran = 2; }}});
        press(Qt::Key_Down);
        press(Qt::Key_Return);
        QCOMPARE(ran, 2);
        QVERIFY(!m_panel->isMenuOpen());
        QVERIFY(m_window->isVisible());
    }

    // Asks GitHub: run it by name.
    void liveUpdate()
    {
        if (!qEnvironmentVariableIsSet("STACKNUDGE_LIVE_TEST"))
            QSKIP("STACKNUDGE_LIVE_TEST isn't set");
        Updater updater;
        QSignalSpy checked(&updater, &Updater::checked);
        updater.check();
        QVERIFY(checked.wait(20'000));
        QVERIFY(checked[0][0].toBool());
    }

    void graphPanes()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        m_panel->tokenHistory()->showSample({{{QDateTime::currentDateTime(), "r", 1, 200, 3, 4}}, {}, {}});
        press(Qt::Key_3, Qt::ControlModifier);
        press(Qt::Key_Right);
        QVERIFY(m_panel->onGraph());
        QCOMPARE(m_panel->graph()["total"].toString(), QString("200"));
        press(Qt::Key_Down);
        QCOMPARE(m_panel->graph()["total"].toString(), QString("205"));
        press(Qt::Key_W);
        QCOMPARE(m_panel->graph()["hours"].toInt(), 6);
        press(Qt::Key_Right);
        QCOMPARE(m_panel->graph()["title"].toString(), QString("Claude"));
        press(Qt::Key_Left);
        QVERIFY(!m_panel->onGraph());
        QCOMPARE(warnings.count(), 0);
    }

    void outcomePanes()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        Handoff one;
        one.sessionId = "s";
        one.agent = "claude";
        one.repo = "/src/app";
        one.branch = "eng-7/one";
        one.tokens = 1000;
        one.updatedAt = QDateTime::currentDateTime();
        Handoff two = one;
        two.branch = "eng-7/two";
        m_panel->outcomeProbe()->showSample({one, two}, {{{one.branchKey(), Outcomes::Status::Merged}}, {}});
        press(Qt::Key_4, Qt::ControlModifier);
        QCOMPARE(m_panel->pageName(), QString("outcomes"));
        QCOMPARE(m_panel->outcomes()["shipped"].toString(), QString("50%"));
        press(Qt::Key_Right);
        QVERIFY(m_panel->onTickets());
        QCOMPARE(m_panel->tickets().size(), 3);
        press(Qt::Key_Down);
        press(Qt::Key_Backspace);
        QCOMPARE(m_panel->tickets().size(), 2);
        // Nothing to open, so it stays.
        press(Qt::Key_Return);
        QVERIFY(m_window->isVisible());
        press(Qt::Key_Left);
        QVERIFY(!m_panel->onTickets());
        QCOMPARE(warnings.count(), 0);
    }

    void pullRequestsTab()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        QCOMPARE(m_panel->tabs().size(), 5);
        m_panel->settings()->openCategory("GitHub");
        m_panel->settings()->moveRow(1);
        m_panel->settings()->activate();
        QCOMPARE(m_panel->tabs(), (QStringList{"Events", "Sessions", "Usage", "Outcomes", "PRs", "Settings"}));
        press(Qt::Key_5, Qt::ControlModifier);
        QCOMPARE(m_panel->pageName(), QString("pulls"));
        press(Qt::Key_Return);
        QVERIFY(m_window->isVisible());
        GitHubFeed::OwnPull mine;
        mine.title = "Mine";
        GitHubFeed::RequestedPull asked;
        asked.title = "Asked";
        asked.people = {"me"};
        m_panel->gitHub()->showSample({"me", {mine}, {asked}});
        press(Qt::Key_Down);
        press(Qt::Key_Down);
        QCOMPARE(m_panel->pullIndex(), 1);
        QCOMPARE(m_panel->pullRequests()[1].toMap()["heading"].toString(), QString("To review \u00B7 1"));
        press(Qt::Key_6, Qt::ControlModifier);
        QCOMPARE(m_panel->pageName(), QString("settings"));
        QCOMPARE(warnings.count(), 0);
    }

    void editingPhrases()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        press(Qt::Key_Comma, Qt::ControlModifier);
        press(Qt::Key_Down);
        press(Qt::Key_Right);
        for (int i = 0; i < 4; ++i)
            press(Qt::Key_Down);
        press(Qt::Key_Return);
        QCOMPARE(m_panel->pageName(), QString("phrases"));
        const qsizetype before = m_panel->phrases().size();
        QVERIFY(before > 10);
        press(Qt::Key_Space);
        QVERIFY(m_panel->phrases()[0].toMap()["off"].toBool());
        press(Qt::Key_Slash);
        type("all set");
        press(Qt::Key_Return);
        QCOMPARE(m_panel->phrases().size(), before + 1);
        QCOMPARE(m_panel->phrases()[m_panel->phraseIndex()].toMap()["phrase"].toString(), QString("all set"));
        press(Qt::Key_Slash);
        type("no");
        press(Qt::Key_Escape);
        QVERIFY(m_window->isVisible());
        QCOMPARE(m_panel->phrases().size(), before + 1);
        press(Qt::Key_Backspace);
        QCOMPARE(m_panel->phrases().size(), before + 1);
        press(Qt::Key_Backspace, Qt::ControlModifier);
        QCOMPARE(m_panel->phrases().size(), before);
        press(Qt::Key_Left);
        QCOMPARE(m_panel->pageName(), QString("settings"));
        QVERIFY(m_panel->settings()->inRows());
        QCOMPARE(warnings.count(), 0);
    }

    void feedRowsOnEvents()
    {
        QSignalSpy warnings(m_engine.get(), &QQmlEngine::warnings);
        addEvent("prompt", true);
        m_panel->store()->append(*NudgeEvent::parse(R"({"agent":"GitHub","event":"other","source":"github","title":"Two","message":"m",
            "members":[{"title":"a","message":"b"},{"title":"c","message":"d"}]})"));
        press(Qt::Key_Up);
        const QUuid id = m_panel->store()->selected()->id;
        press(Qt::Key_Space);
        QVERIFY(m_panel->store()->isExpanded(id));
        press(Qt::Key_Left);
        QVERIFY(!m_panel->store()->isExpanded(id));
        // Any key but C backs out of clearing, and does nothing else.
        press(Qt::Key_C);
        press(Qt::Key_Backspace);
        QCOMPARE(m_panel->store()->count(), 2);
        press(Qt::Key_C);
        press(Qt::Key_C);
        QCOMPARE(m_panel->store()->count(), 1);
        QCOMPARE(warnings.count(), 0);
    }

    void changingASetting()
    {
        press(Qt::Key_Comma, Qt::ControlModifier);
        for (int i = 0; i < 3; ++i)
            press(Qt::Key_Down);
        press(Qt::Key_Right);
        press(Qt::Key_Down);
        press(Qt::Key_Down);
        press(Qt::Key_Right);
        QCOMPARE(m_panel->settings()->choice("STACKNUDGE_QUOTA_THRESHOLD"), 80);
        press(Qt::Key_Space);
        press(Qt::Key_Right);
        press(Qt::Key_Space);
        QCOMPARE(m_panel->settings()->choice("STACKNUDGE_QUOTA_THRESHOLD"), 90);
        QCOMPARE(Config::load().text("STACKNUDGE_QUOTA_THRESHOLD"), QString("90"));
        press(Qt::Key_Left);
        QVERIFY(!m_panel->settings()->inRows());
    }

    // Asks the real GitHub, through gh. Run by hand, as liveData is.
    void liveGitHub()
    {
        if (!qEnvironmentVariableIsSet("STACKNUDGE_LIVE_TEST"))
            QSKIP("STACKNUDGE_LIVE_TEST isn't set");
        GitHubWatch watch(m_home.filePath("github-feed.json"));
        QSignalSpy changed(&watch, &GitHubWatch::changed);
        for (int i = 0; i < 2; ++i) {
            QElapsedTimer took;
            took.start();
            watch.refresh(true);
            QTRY_VERIFY_WITH_TIMEOUT(!watch.isBusy(), 60'000);
            QVERIFY(watch.snapshot());
            qInfo() << watch.snapshot()->mine.size() << "yours," << watch.snapshot()->requested.size() << "to review,"
                    << changed.count() << "announced," << took.elapsed() << "ms";
        }
        // The first look is silent.
        QVERIFY(GitHubFeed::State::parse([this] { QFile f(m_home.filePath("github-feed.json")); return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray(); }()));
    }

    // Against this machine's own agents, which are only looked at; the hooks go
    // into the folder STACKNUDGE_WSL_HOME names. Run by hand:
    //   set STACKNUDGE_LIVE_TEST=1 & test_app liveData
    void liveData()
    {
        if (!qEnvironmentVariableIsSet("STACKNUDGE_LIVE_TEST"))
            QSKIP("STACKNUDGE_LIVE_TEST isn't set");

        const QByteArray fakeHome = qgetenv("STACKNUDGE_WSL_HOME");
        qunsetenv("STACKNUDGE_WSL_HOME");
        SessionScanner scanner;
        QSignalSpy scanned(&scanner, &SessionScanner::scanned);
        scanner.scan();
        QVERIFY(scanned.wait(8000));
        for (const AgentSession &session : scanned[0][0].value<QList<AgentSession>>())
            qInfo() << session.agent << session.distro << session.pid << session.displayPath() << session.status
                    << session.contextLabel();

        UsageProbe usage;
        usage.refresh();
        QTRY_VERIFY_WITH_TIMEOUT(usage.hasAnswered(), 60'000);
        for (const UsageReading &reading : usage.readings()) {
            qInfo() << reading.agent << reading.place << reading.plan << reading.problem;
            for (const QuotaTier &tier : reading.tiers)
                qInfo() << "   " << tier.name << tier.used << tier.resetLabel(QDateTime::currentDateTime());
        }

        TokenHistory tokens;
        tokens.refresh();
        QTRY_VERIFY_WITH_TIMEOUT(tokens.hasAnswered(), 30'000);
        QElapsedTimer second;
        second.start();
        const qsizetype turns = tokens.turns("codex").size();
        QSignalSpy again(&tokens, &TokenHistory::updated);
        tokens.refresh();
        QTRY_VERIFY_WITH_TIMEOUT(!tokens.isBusy() && again.count() > 0, 30'000);
        QVERIFY(tokens.turns("codex").size() <= turns + 50);
        qInfo() << "reading again took" << second.elapsed() << "ms, next in" << tokens.secondsBetween() << "s";
        qInfo() << "turns today" << tokens.turns("claude").size() << tokens.turns("codex").size();
        SessionLauncher launcher;
        bool answered = false;
        launcher.findRecent([&answered](const QList<RecentSession> &found) {
            answered = true;
            for (const RecentSession &session : found.mid(0, 3))
                qInfo() << session.distro << session.folder << session.title;
        });
        QTRY_VERIFY_WITH_TIMEOUT(answered, 15'000);

        // STACKNUDGE_LIVE_REPO is "distro:folder:session id".
        if (const QStringList live = qEnvironmentVariable("STACKNUDGE_LIVE_REPO").split(u':'); live.size() == 3) {
            OutcomeProbe outcomes({});
            QSignalSpy captured(&outcomes, &OutcomeProbe::captured);
            outcomes.capture(live[0], live[1], "claude", live[2]);
            QVERIFY(captured.wait(15'000));
            outcomes.refresh(false);
            QTRY_VERIFY_WITH_TIMEOUT(!outcomes.isBusy(), 30'000);
            const Handoff work = outcomes.ledger().all().first();
            qInfo() << work.repo << work.branch << work.model << work.tokens << work.files
                    << Outcomes::statusLabel(outcomes.state().status.value(work.branchKey()));
            QByteArray pulls;
            Wsl::shell(live[0], Outcomes::pullRequestScript("cli/cli", {"trunk", "no-such-branch"}), 20'000, this,
                       [&pulls](const QByteArray &output) { pulls = output + ' '; });
            QTRY_VERIFY_WITH_TIMEOUT(!pulls.isEmpty(), 25'000);
            QVERIFY(outcomes.state().status.contains(work.branchKey()));
            QVERIFY2(pulls.contains("\"repository\":{\"b0\""), pulls.left(300));
        }

        if (fakeHome.isEmpty())
            return;
        qputenv("STACKNUDGE_WSL_HOME", fakeHome);
        HookInstaller hooks;
        QSignalSpy failed(&hooks, &HookInstaller::failed);
        hooks.refresh();
        QTest::qWait(1500);
        QString id;
        for (auto it = hooks.targets().cbegin(); it != hooks.targets().cend(); ++it) {
            qInfo() << it.key() << int(it->state);
            if (it->agent == "claude-code" && !it->distro.isEmpty())
                id = it.key();
        }
        QVERIFY(!id.isEmpty());
        using HookSetup::State;
        QCOMPARE(hooks.targets()[id].state, State::Missing);
        hooks.toggle(id);
        QTRY_COMPARE(hooks.targets()[id].state, State::Connected);
        QCOMPARE(failed.count(), 0);
    }
};

// Stands in for stackvox when a copy of this is run as it: answers from
// "replies", a line of JSON for each command and "speak", and notes each request.
static int pretendToBeStackvox(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    QFile replies("replies");
    if (!replies.open(QIODevice::ReadOnly) || replies.peek(4) == "exit") {
        fputs("no library\n", stderr);
        return 1;
    }
    QLocalServer server;
    server.listen(app.arguments().value(2));
    QObject::connect(&server, &QLocalServer::newConnection, &server, [&server] {
        QLocalSocket *socket = server.nextPendingConnection();
        QObject::connect(socket, &QLocalSocket::readyRead, socket, [socket] {
            if (!socket->canReadLine())
                return;
            const QByteArray line = socket->readLine();
            QFile log("requests");
            if (log.open(QIODevice::Append))
                log.write(line);
            log.close();
            const QString command = QJsonDocument::fromJson(line)["command"].toString("speak");
            QFile file("replies");
            if (!file.open(QIODevice::ReadOnly))
                return;
            const QJsonValue reply = QJsonDocument::fromJson(file.readAll())[command];
            socket->write(reply.isObject() ? QJsonDocument(reply.toObject()).toJson(QJsonDocument::Compact) : reply.toString("ok").toUtf8());
            socket->write("\n");
            socket->flush();
            socket->disconnectFromServer();
        });
    });
    // As it does: gone when whoever started it is.
    std::thread([] {
        while (fgetc(stdin) != EOF) {}
        std::_Exit(0);
    }).detach();
    return app.exec();
}

int main(int argc, char **argv)
{
#ifndef Q_OS_WIN
    if (argc > 1 && qstrcmp(argv[1], "--sit") == 0)
        return int(sleep(30));
#endif
    if (argc > 1 && qstrcmp(argv[1], "--pipe") == 0)
        return pretendToBeStackvox(argc, argv);
    QApplication app(argc, argv);
    TestApp test;
    return QTest::qExec(&test, argc, argv);
}

#include "test_app.moc"
