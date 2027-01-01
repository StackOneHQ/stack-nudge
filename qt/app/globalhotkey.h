#pragma once

#include "keyactions.h"

#include <QAbstractNativeEventFilter>
#include <QObject>

class GlobalHotkey : public QObject, public QAbstractNativeEventFilter
{
    Q_OBJECT

public:
    explicit GlobalHotkey(QObject *parent = nullptr);
    ~GlobalHotkey() override;

    // Replaces the one before. False when another app already holds the
    // combination, and then there is none.
    bool registerKey(const HotkeySpec &spec);

    void unregisterKey();

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

signals:
    void triggered();

private:
    bool m_registered = false;
};
