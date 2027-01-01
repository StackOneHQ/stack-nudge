#include "updater.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QNetworkReply>
#include <QProcess>
#include <QSaveFile>

bool Updater::isInstalled()
{
    return QFile::exists(QCoreApplication::applicationDirPath() + "/unins000.exe");
}

QString Updater::currentVersion()
{
    return QStringLiteral(STACKNUDGE_VERSION);
}

void Updater::setState(State state)
{
    m_state = state;
    emit changed();
}

void Updater::fail(const QString &problem)
{
    setState(m_release.installer.isEmpty() ? State::Idle : State::Available);
    emit failed(problem);
}

// `timeoutMs` is how long it may go without hearing anything.
QNetworkReply *Updater::get(const QUrl &url, int timeoutMs)
{
    QNetworkRequest request(url);
    request.setHeader(QNetworkRequest::UserAgentHeader, "stack-nudge");
    request.setTransferTimeout(timeoutMs);
    QNetworkReply *reply = m_network.get(request);
    connect(reply, &QNetworkReply::finished, reply, &QObject::deleteLater);
    return reply;
}

void Updater::check()
{
    if (isBusy())
        return;
    setState(State::Checking);
    QNetworkReply *reply = get(QUrl(Update::latestUrl), 15'000);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        const auto release = reply->error() ? std::nullopt : Update::parse(reply->readAll());
        // An update already found stays on offer when GitHub can't be reached.
        if (release)
            m_release = Update::isNewer(release->version, currentVersion()) ? *release : Update::Release();
        setState(m_release.installer.isEmpty() ? State::Idle : State::Available);
        emit checked(release.has_value());
    });
}

void Updater::download(const Update::Release &release)
{
    if (isBusy())
        return;
    m_release = release;
    m_percent = 0;
    setState(State::Downloading);
    QNetworkReply *checksum = get(release.checksum, 15'000);
    connect(checksum, &QNetworkReply::finished, this, [this, checksum, release] {
        if (checksum->error()) {
            fail(tr("Couldn't download the update's checksum."));
            return;
        }
        const QByteArray expected = checksum->readAll();
        QNetworkReply *reply = get(release.installer, 30'000);
        connect(reply, &QNetworkReply::downloadProgress, this, [this](qint64 received, qint64 total) {
            const int percent = total > 0 ? int(received * 100 / total) : 0;
            if (percent != m_percent) {
                m_percent = percent;
                emit changed();
            }
        });
        connect(reply, &QNetworkReply::finished, this, [this, reply, release, expected] {
            if (reply->error()) {
                fail(tr("The update's download stopped."));
                return;
            }
            const QByteArray installer = reply->readAll();
            if (!Update::matches(expected, release.installerName,
                                 QCryptographicHash::hash(installer, QCryptographicHash::Sha256).toHex())) {
                fail(tr("The update doesn't match its checksum, so it wasn't installed."));
                return;
            }
            const QDir folder(QDir::temp().filePath("stack-nudge-update"));
            QSaveFile file(folder.filePath(release.installerName));
            if (!folder.mkpath(".") || !file.open(QIODevice::WriteOnly) || file.write(installer) != installer.size()
                || !file.commit()) {
                fail(tr("Couldn't save the update."));
                return;
            }
            setState(State::Installing);
            emit downloaded(file.fileName());
        });
    });
}

bool Updater::install(const QString &installer)
{
    if (QProcess::startDetached(installer, {"/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/RELAUNCH=1"}))
        return true;
    fail(tr("Couldn't start the update's installer."));
    return false;
}
