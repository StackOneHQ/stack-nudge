#pragma once

#include "keyactions.h"

#include <QAbstractNativeEventFilter>
#include <QObject>

class GlobalHotkey : public QObject, public QAbstractNativeEventFilter
{
    Q_OBJECT

public:
    // `id` tells the app's own hotkeys apart.
    explicit GlobalHotkey(int id, QObject *parent = nullptr);
    ~GlobalHotkey() override;

    // Replaces the one before. False when another app already holds the
    // combination, and then there is none.
    bool registerKey(const HotkeySpec &spec);

    void unregisterKey();

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

signals:
    void triggered();

private:
    const int m_id;
    bool m_registered = false;
};
