#include "slacknotifier.h"

#include "wsl.h"

#include <windows.h>

namespace {

const QString tokenKey = QStringLiteral("STACKNUDGE_SLACK_BOT_TOKEN");
const QString memberKey = QStringLiteral("STACKNUDGE_SLACK_MEMBER_ID");

}

SlackNotifier::SlackNotifier(Config &config, SettingsModel &settings, QObject *parent, const QString &secretName, const QUrl &api)
    : QObject(parent), m_config(config), m_settings(settings), m_secret(secretName), m_client(api)
{
    showRows();
}

qint64 SlackNotifier::idleSeconds()
{
    LASTINPUTINFO last{sizeof last, 0};
    return GetLastInputInfo(&last) ? (GetTickCount() - last.dwTime) / 1000 : 0;
}

void SlackNotifier::start()
{
    const QString planted = Slack::readSetup(m_config.text(tokenKey)).token;
    // The line only goes once the token is safe somewhere else.
    if (!planted.isEmpty() && m_secret.write(planted))
        m_config.set(tokenKey, {});
    m_token = m_secret.read();
    showRows();
}

void SlackNotifier::showRows()
{
    m_settings.setRow("slack-paste", m_token.isEmpty() ? tr("No bot token yet") : tr("Bot token saved"), !m_token.isEmpty());
    m_settings.setRow("slack-find", member().isEmpty() ? tr("Not set") : m_memberName.isEmpty() ? member() : m_memberName,
                      !member().isEmpty());
    m_settings.setRow("slack-test", m_problem.isEmpty() ? QString() : tr("Last message failed"));
}

void SlackNotifier::setMember(const QString &id, const QString &name)
{
    m_config.set(memberKey, id);
    m_memberName = name;
}

void SlackNotifier::paste(const QString &text)
{
    const Slack::Setup setup = Slack::readSetup(text);
    if (setup.isEmpty()) {
        emit said(tr("Copy a bot token (xoxb-\u2026) or a member ID (U\u2026) first."));
        return;
    }
    if (!setup.token.isEmpty()) {
        if (!m_secret.write(setup.token)) {
            emit said(tr("Windows couldn't save the token."));
            return;
        }
        m_token = setup.token;
        m_problem.clear();
    }
    if (!setup.member.isEmpty())
        setMember(setup.member, {});
    showRows();
    if (member().isEmpty())
        findMe();
    else
        emit said(setup.token.isEmpty() ? tr("Member ID saved.") : tr("Bot token saved. Send a test message next."));
}

void SlackNotifier::findMe()
{
    if (m_token.isEmpty()) {
        emit said(tr("Paste a bot token first."));
        return;
    }
    emit said(tr("Looking you up\u2026"));
    Wsl::runningDistros(this, [this](const QStringList &distros) { lookUp(QStringList{QString()} + distros); });
}

// Windows' own git first, then each distro's, until one has an email.
void SlackNotifier::lookUp(const QStringList &places)
{
    if (places.isEmpty()) {
        emit said(tr("git has no email to look you up by. Paste your member ID instead."));
        return;
    }
    Wsl::shell(places.first(), "git config --global --get user.email\n", 8000, this, [this, places](const QByteArray &output) {
        const QString email = QString::fromUtf8(output).trimmed();
        if (!email.contains(u'@')) {
            lookUp(places.mid(1));
            return;
        }
        m_client.findMember(m_token, email, [this](const Slack::Member &found) {
            if (found.id.isEmpty()) {
                emit said(found.problem);
                return;
            }
            setMember(found.id, found.name);
            showRows();
            emit said(tr("Found %1. Not you? Paste your member ID.").arg(found.name));
        });
    });
}

void SlackNotifier::sendTest()
{
    if (m_token.isEmpty() || member().isEmpty()) {
        emit said(m_token.isEmpty() ? tr("Paste a bot token first.") : tr("Set who to message first."));
        return;
    }
    emit said(tr("Sending\u2026"));
    m_client.send(m_token, member(), tr("StackNudge is connected. This is a test message."), [this](const QString &problem) {
        m_problem = problem;
        if (problem.isEmpty())
            m_config.set("STACKNUDGE_SLACK", "true");
        showRows();
        emit said(problem.isEmpty() ? tr("Sent. Slack messages are on.") : problem);
    });
}

void SlackNotifier::notify(const NudgeEvent &event, const QString &name, bool isSessionMuted, bool isReminder)
{
    if (m_token.isEmpty() || member().isEmpty())
        return;
    const Slack::Rules rules{m_settings.flag("STACKNUDGE_SLACK"), m_settings.flag("STACKNUDGE_SLACK_STOP"),
                             m_settings.choice("STACKNUDGE_SLACK_IDLE_MIN")};
    if (!Slack::shouldSend(event, isReminder, isSessionMuted, rules, idleSeconds()))
        return;
    int folded = 0;
    if (event.kind == NudgeEvent::Kind::Stop) {
        const auto allowed = m_stops.allow(QDateTime::currentDateTime());
        if (!allowed)
            return;
        folded = *allowed;
    }
    m_client.send(m_token, member(), Slack::text(event, name, m_settings.flag("STACKNUDGE_SLACK_DETAIL"), isReminder, folded),
                  [this](const QString &problem) {
        m_problem = problem;
        showRows();
    });
}

void SlackNotifier::tick()
{
    m_stops.seen(idleSeconds(), m_settings.choice("STACKNUDGE_SLACK_IDLE_MIN"), QDateTime::currentDateTime());
}
