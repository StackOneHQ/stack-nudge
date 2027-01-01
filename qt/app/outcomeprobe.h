#pragma once

#include "outcomes.h"

#include <QObject>
#include <QSet>

// Records what each finished turn left behind, and asks git, and GitHub if
// that's on, what became of it since.
class OutcomeProbe : public QObject
{
    Q_OBJECT

public:
    explicit OutcomeProbe(const QString &ledgerPath, QObject *parent = nullptr);

    HandoffLedger &ledger() { return m_ledger; }
    const HandoffLedger &ledger() const { return m_ledger; }
    const Outcomes::State &state() const { return m_state; }

    void capture(const QString &distro, const QString &folder, const QString &agent, const QString &sessionId);
    void refresh(bool withPullRequests);
    bool isBusy() const { return m_waiting > 0; }
    void showSample(const QList<Handoff> &handoffs, const Outcomes::State &state);

signals:
    void updated();
    void captured();

private:
    void askGitHub(const QString &distro, const QList<Handoff> &handoffs, const Outcomes::Report &report);
    void finish();

    HandoffLedger m_ledger;
    Outcomes::State m_state;
    int m_waiting = 0;
};
