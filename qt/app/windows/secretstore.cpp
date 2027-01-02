#include "secretstore.h"

#include <windows.h>

#include <wincred.h>

QString SecretStore::read() const
{
    PCREDENTIALW found = nullptr;
    if (!CredReadW(reinterpret_cast<const wchar_t *>(m_name.utf16()), CRED_TYPE_GENERIC, 0, &found))
        return {};
    const QString secret = QString::fromUtf8(reinterpret_cast<const char *>(found->CredentialBlob), found->CredentialBlobSize);
    CredFree(found);
    return secret;
}

bool SecretStore::write(const QString &secret)
{
    QByteArray bytes = secret.toUtf8();
    std::wstring name = m_name.toStdWString();
    std::wstring user = L"StackNudge";
    CREDENTIALW entry{};
    entry.Type = CRED_TYPE_GENERIC;
    entry.TargetName = name.data();
    entry.UserName = user.data();
    entry.CredentialBlob = reinterpret_cast<BYTE *>(bytes.data());
    entry.CredentialBlobSize = DWORD(bytes.size());
    entry.Persist = CRED_PERSIST_LOCAL_MACHINE;
    return CredWriteW(&entry, 0);
}

void SecretStore::remove()
{
    CredDeleteW(reinterpret_cast<const wchar_t *>(m_name.utf16()), CRED_TYPE_GENERIC, 0);
}
