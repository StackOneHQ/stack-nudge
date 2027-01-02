// Drives the real hook executable against a server on a throwaway pipe.

#include "config.h"
#include "eventserver.h"

#include <QElapsedTimer>
#include <QProcess>
#include <QTemporaryDir>
#include <QTest>

static QString hookPath;

class TestHook : public QObject
{
    Q_OBJECT

private:
    EventServer m_server;
    QList<NudgeEvent> m_received;

    static void start(QProcess &hook, const QString &kind, const QByteArray &json, const QString &entrypoint = {})
    {
        auto env = QProcessEnvironment::systemEnvironment();
        env.insert(QStringLiteral("CLAUDE_CODE_ENTRYPOINT"), entrypoint);
        hook.setProcessEnvironment(env);
        hook.start(hookPath, {QStringLiteral("claude-code"), kind});
        hook.write(json);
        hook.closeWriteChannel();
    }

private slots:
    void initTestCase()
    {
        const QString pipe = QStringLiteral("stack-nudge-hook-test-%1").arg(QCoreApplication::applicationPid());
        qputenv("STACKNUDGE_PIPE", pipe.toUtf8());
        QVERIFY(m_server.listen(pipe));
        connect(&m_server, &EventServer::received, this, [this](const NudgeEvent &e) { m_received.append(e); });
    }
    void init() { m_received.clear(); }

    void decisions_data()
    {
        QTest::addColumn<int>("reply");
        QTest::addColumn<QByteArray>("expected");
        QTest::newRow("allow") << int(EventServer::Reply::Allow) << QByteArray(R"("behavior":"allow")");
        QTest::newRow("deny") << int(EventServer::Reply::Deny) << QByteArray(R"("behavior":"deny")");
        QTest::newRow("release") << int(EventServer::Reply::Release) << QByteArray();
    }
    void decisions()
    {
        QFETCH(int, reply);
        QFETCH(QByteArray, expected);
        QProcess hook;
        start(hook, QStringLiteral("permission"), R"({"tool_name":"Bash","tool_input":{"command":"ls"}})");
        QTRY_COMPARE(m_received.size(), 1);
        QCOMPARE(m_received[0].message, QStringLiteral("ls"));
        QCOMPARE(hook.state(), QProcess::Running);
        m_server.reply(m_received[0].id, EventServer::Reply(reply));
        QTRY_COMPARE(hook.state(), QProcess::NotRunning);
        const QByteArray out = hook.readAllStandardOutput().trimmed();
        if (expected.isEmpty())
            QVERIFY(out.isEmpty());
        else
            QVERIFY2(out.contains(expected), out);
    }

    void subagentsCanBeLeftOut()
    {
        QTemporaryDir home;
        qputenv("STACKNUDGE_HOME", home.path().toUtf8());
        const QByteArray asks = R"({"tool_name":"AskUserQuestion","agent_id":"a1","agent_type":"Explore"})";
        QProcess shown;
        start(shown, QStringLiteral("permission"), asks);
        QTRY_COMPARE(shown.state(), QProcess::NotRunning);
        QTRY_COMPARE(m_received.size(), 1);
        QVERIFY(m_received[0].title.contains("Explore"));

        Config::load(home.filePath("config")).set("STACKNUDGE_SUBAGENT_NUDGES", "off");
        QProcess left;
        start(left, QStringLiteral("permission"), asks);
        QTRY_COMPARE(left.state(), QProcess::NotRunning);
        QProcess own;
        start(own, QStringLiteral("stop"), "{}");
        QTRY_COMPARE(own.state(), QProcess::NotRunning);
        QTRY_COMPARE(m_received.size(), 2);
        QCOMPARE(m_received[1].kind, NudgeEvent::Kind::Stop);
        qunsetenv("STACKNUDGE_HOME");
    }

    void stopAndQuestionsDontWait()
    {
        QProcess stop;
        start(stop, QStringLiteral("stop"), "{}");
        QTRY_COMPARE(stop.state(), QProcess::NotRunning);
        QProcess question;
        start(question, QStringLiteral("permission"), R"({"tool_name":"AskUserQuestion"})");
        QTRY_COMPARE(question.state(), QProcess::NotRunning);
        QTRY_COMPARE(m_received.size(), 2);
        QVERIFY(question.readAllStandardOutput().isEmpty());
    }

    void headlessSendsNothing()
    {
        QProcess hook;
        start(hook, QStringLiteral("permission"), R"({"tool_name":"Bash"})", QStringLiteral("sdk-cli"));
        QTRY_COMPARE(hook.state(), QProcess::NotRunning);
        QTest::qWait(100);
        QVERIFY(m_received.isEmpty());
    }

    void withoutTheAppItLeavesAtOnce()
    {
        QProcess hook;
        auto env = QProcessEnvironment::systemEnvironment();
        env.insert(QStringLiteral("STACKNUDGE_PIPE"), QStringLiteral("stack-nudge-nobody-home"));
        hook.setProcessEnvironment(env);
        QElapsedTimer timer;
        timer.start();
        hook.start(hookPath, {QStringLiteral("claude-code"), QStringLiteral("permission")});
        hook.write(R"({"tool_name":"Bash"})");
        hook.closeWriteChannel();
        QTRY_COMPARE(hook.state(), QProcess::NotRunning);
        QVERIFY(timer.elapsed() < 3000);
        QVERIFY(hook.readAllStandardOutput().isEmpty());
    }
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    hookPath = QString::fromLocal8Bit(argv[1]);
    TestHook test;
    return QTest::qExec(&test);
}
#include "test_hook.moc"
