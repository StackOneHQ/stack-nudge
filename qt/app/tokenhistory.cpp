#include "tokenhistory.h"

#include "wsl.h"

#include <QCoreApplication>
#include <QDir>
#include <QPointer>
#include <QThreadPool>

void TokenHistory::refresh()
{
    if (isBusy())
        return;
    m_waiting = 1;
    m_started.start();
    Wsl::runningDistros(this, [this](const QStringList &distros) {
        m_waiting = int(distros.size()) + 1;
        const QPointer<TokenHistory> self(this);
        const QString home = QDir::homePath();
        QThreadPool::globalInstance()->start([self, home, transcripts = m_transcripts] {
            const UsageHistory::Turns turns{transcripts->read(home + "/.claude/projects", UsageHistory::Source::Claude, 1),
                                            transcripts->read(home + "/.codex/sessions", UsageHistory::Source::Codex, 1),
                                            transcripts->read(home + "/.pi/agent/sessions", UsageHistory::Source::Pi, 1)};
            QMetaObject::invokeMethod(qApp, [self, turns] {
                if (self)
                    self->finish({}, turns);
            });
        });
        for (const QString &distro : distros) {
            Wsl::run(distro, UsageHistory::scanScript(), 30'000, this, [this, distro](const QByteArray &output) {
                finish(distro, UsageHistory::parseScan(output));
            });
        }
    });
}

void TokenHistory::finish(const QString &place, const UsageHistory::Turns &turns)
{
    m_places.insert(place, {UsageHistory::collapse(turns.claude), UsageHistory::collapse(turns.codex), UsageHistory::collapse(turns.pi)});
    if (--m_waiting == 0) {
        m_answered = true;
        m_lastSeconds = m_started.isValid() ? int(m_started.elapsed() / 1000) : 0;
    }
    emit updated();
}

QList<TokenTurn> TokenHistory::turns(const QString &agent) const
{
    QList<TokenTurn> all;
    for (const UsageHistory::Turns &turns : m_places)
        all += agent == "codex" ? turns.codex : agent == "pi" ? turns.pi : turns.claude;
    return all;
}

void TokenHistory::showSample(const UsageHistory::Turns &turns)
{
    m_waiting = 1;
    finish({}, turns);
}
