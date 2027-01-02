#pragma once

#include "sessionlaunch.h"

#include <QObject>

#include <functional>

// Finds sessions to resume and folders to start one in, and opens a terminal
// on the one chosen.
class SessionLauncher : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    using Found = std::function<void(const QList<RecentSession> &)>;
    void findRecent(Found done);
    // Git checkouts under `root`. They have a folder and no id.
    void findRepos(const QString &root, Found done);
    bool open(const RecentSession &session);
};
