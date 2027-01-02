#pragma once

#include <QString>

// One secret under a name, where the system keeps passwords: Credential
// Manager, the Mac's Keychain, or the Secret Service on Linux.
class SecretStore
{
public:
    explicit SecretStore(const QString &name) : m_name(name) {}

    QString read() const;       // empty when there is none
    bool write(const QString &secret);
    void remove();

private:
    QString m_name;
};
