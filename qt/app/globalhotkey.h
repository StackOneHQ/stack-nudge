#pragma once

#include "keyactions.h"

#include <QObject>

#include <memory>

// A shortcut that works whatever app you're in.
class GlobalHotkey : public QObject
{
    Q_OBJECT

public:
    // `id` tells the app's own hotkeys apart.
    explicit GlobalHotkey(int id, QObject *parent = nullptr);
    ~GlobalHotkey() override;

    // Whether this system lets an app have one.
    static bool isAvailable();

    // Replaces the one before. False when another app already holds the
    // combination, and then there is none.
    bool registerKey(const HotkeySpec &spec);

    void unregisterKey();

signals:
    void triggered();

private:
    struct Platform;
    std::unique_ptr<Platform> m_platform;
};
