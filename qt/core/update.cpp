#include "update.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QVersionNumber>

std::optional<Update::Release> Update::parse(const QByteArray &json)
{
    const QJsonObject root = QJsonDocument::fromJson(json).object();
    QString version = root["tag_name"].toString();
    if (version.startsWith(u'v'))
        version.remove(0, 1);
    if (QVersionNumber::fromString(version).isNull())
        return std::nullopt;

    Release release{version, QStringLiteral("stack-nudge-%1-windows-x64-setup.exe").arg(version), {}, {}, {}};
    const auto trusted = [](const QJsonValue &link) {
        const QString url = link.toString();
        return url.startsWith("https://github.com/StackOneHQ/stack-nudge/") ? QUrl(url) : QUrl();
    };
    release.page = trusted(root["html_url"]);
    const QJsonArray assets = root["assets"].toArray();
    for (const QJsonValue &asset : assets) {
        const QString name = asset["name"].toString();
        if (name == release.installerName)
            release.installer = trusted(asset["browser_download_url"]);
        else if (name == release.installerName + ".sha256")
            release.checksum = trusted(asset["browser_download_url"]);
    }
    if (release.installer.isEmpty() || release.checksum.isEmpty())
        release.installer = release.checksum = QUrl();
    return release;
}

bool Update::isNewer(const QString &version, const QString &current)
{
    return QVersionNumber::fromString(version) > QVersionNumber::fromString(current);
}

bool Update::matches(const QByteArray &checksumFile, const QString &name, const QByteArray &hash)
{
    const QList<QByteArray> lines = checksumFile.split('\n');
    for (const QByteArray &line : lines) {
        const QList<QByteArray> words = line.simplified().split(' ');
        if (words.size() == 2 && words[1] == name.toUtf8())
            return hash.size() == 64 && words[0].toLower() == hash;
    }
    return false;
}
