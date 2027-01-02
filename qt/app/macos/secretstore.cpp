#include "secretstore.h"

#include <QByteArray>

#include <Security/Security.h>

namespace {

CFMutableDictionaryRef queryFor(const QString &name)
{
    CFMutableDictionaryRef query = CFDictionaryCreateMutable(nullptr, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const CFStringRef service = name.toCFString();
    CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
    CFDictionarySetValue(query, kSecAttrService, service);
    CFDictionarySetValue(query, kSecAttrAccount, CFSTR("StackNudge"));
    CFRelease(service);
    return query;
}

}

QString SecretStore::read() const
{
    CFMutableDictionaryRef query = queryFor(m_name);
    CFDictionarySetValue(query, kSecReturnData, kCFBooleanTrue);
    CFTypeRef found = nullptr;
    const OSStatus status = SecItemCopyMatching(query, &found);
    CFRelease(query);
    if (status != errSecSuccess || !found)
        return {};
    const QString secret = QString::fromUtf8(QByteArray::fromCFData(static_cast<CFDataRef>(found)));
    CFRelease(found);
    return secret;
}

bool SecretStore::write(const QString &secret)
{
    const CFDataRef data = secret.toUtf8().toCFData();
    CFMutableDictionaryRef query = queryFor(m_name);
    const void *key = kSecValueData;
    const void *value = data;
    const CFDictionaryRef change = CFDictionaryCreate(nullptr, &key, &value, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    // Changed in place, so that failing leaves the one that was there.
    OSStatus status = SecItemUpdate(query, change);
    if (status == errSecItemNotFound) {
        CFDictionarySetValue(query, kSecValueData, data);
        status = SecItemAdd(query, nullptr);
    }
    CFRelease(change);
    CFRelease(query);
    CFRelease(data);
    return status == errSecSuccess;
}

void SecretStore::remove()
{
    CFMutableDictionaryRef query = queryFor(m_name);
    SecItemDelete(query);
    CFRelease(query);
}
