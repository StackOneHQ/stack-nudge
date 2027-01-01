#pragma once

#include "update.h"

#include <QNetworkAccessManager>
#include <QObject>

#include <functional>

// Finds a newer release on GitHub, downloads its installer and checks it
// against the published checksum.
class Updater : public QObject
{
    Q_OBJECT

public:
    enum class State { Idle, Checking, Available, Downloading, Installing };

    using QObject::QObject;

    // Whether this copy came from the installer, and so can be replaced by it.
    static bool isInstalled();
    static QString currentVersion();

    State state() const { return m_state; }
    bool isBusy() const { return m_state == State::Checking || m_state == State::Downloading || m_state == State::Installing; }
    bool isAvailable() const { return m_state == State::Available; }
    const Update::Release &release() const { return m_release; }
    int percent() const { return m_percent; }

    void check();
    void download(const Update::Release &release);
    // Starts the installer, which closes this copy and opens the new one.
    bool install(const QString &installer);

signals:
    void changed();
    // After check(): whether GitHub answered.
    void checked(bool answered);
    void downloaded(const QString &installer);
    void failed(const QString &problem);

private:
    void setState(State state);
    void fail(const QString &problem);
    QNetworkReply *get(const QUrl &url, int timeoutMs);

    QNetworkAccessManager m_network;
    State m_state = State::Idle;
    Update::Release m_release;
    int m_percent = 0;
};
