#pragma once

#include <QByteArray>
#include <QString>
#include <QUrl>

#include <optional>

// Reading what GitHub says about a release.
namespace Update {

struct Release
{
    QString version;            // "2.17.0"
    QString installerName;
    QUrl installer;
    QUrl checksum;              // the .sha256 beside it
    QUrl page;
};

inline constexpr char latestUrl[] = "https://api.github.com/repos/StackOneHQ/stack-nudge/releases/latest";
inline constexpr char pageUrl[] = "https://github.com/StackOneHQ/stack-nudge/releases/latest";

// Nothing if it isn't a release. One without an installer and its checksum has
// empty links: they're attached some minutes after a release is made.
std::optional<Release> parse(const QByteArray &json);
bool isNewer(const QString &version, const QString &current);
// Whether the line for `name` in a .sha256 file gives this hash, in hex.
bool matches(const QByteArray &checksumFile, const QString &name, const QByteArray &hash);

}
