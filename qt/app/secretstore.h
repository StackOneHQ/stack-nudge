#pragma once

#include <QString>

// One secret in Windows' Credential Manager, under a name. It's encrypted for
// your Windows account.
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
