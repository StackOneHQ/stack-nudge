#include "secretstore.h"

#include <QProcess>

#include <optional>

namespace {

// Through libsecret's own tool, which both GNOME's and KDE's keyrings answer.
std::optional<QByteArray> secretTool(const QStringList &arguments, const QByteArray &input = {})
{
    QProcess tool;
    tool.setStandardErrorFile(QProcess::nullDevice());
    tool.start("secret-tool", arguments);
    if (!tool.waitForStarted(1000))
        return std::nullopt;
    tool.write(input);
    tool.closeWriteChannel();
    if (!tool.waitForFinished(5000)) {
        tool.kill();
        tool.waitForFinished(500);
        return std::nullopt;
    }
    return tool.exitCode() == 0 ? std::optional(tool.readAllStandardOutput()) : std::nullopt;
}

}

QString SecretStore::read() const
{
    return QString::fromUtf8(secretTool({"lookup", "service", m_name}).value_or(QByteArray()));
}

bool SecretStore::write(const QString &secret)
{
    return secretTool({"store", "--label=StackNudge", "service", m_name}, secret.toUtf8()).has_value();
}

void SecretStore::remove()
{
    secretTool({"clear", "service", m_name});
}
