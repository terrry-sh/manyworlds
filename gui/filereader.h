#pragma once

#include "connection.h"
#include <QClipboard>
#include <QFileSystemWatcher>
#include <QGuiApplication>

// A dedicated connection keeps listings and previews off the input channel.
// Coalesce changes while a read is in flight and ignore superseded results.
class FileReader : public QObject {
    Q_OBJECT
    Connection connection;
    QFileSystemWatcher watcher;
    QTimer refresh;
    QJsonObject request;
    QString path;
    bool connected = false, busy = false, pending = false;

    void read() {
        if (!connected || busy || request.isEmpty()) return;
        pending = false;
        busy = connection.send(request);
    }

public:
    FileReader() {
        refresh.setSingleShot(true);
        refresh.setInterval(200);
        connect(&refresh, &QTimer::timeout, this, [this] {
            pending = true;
            read();
        });
        auto changed = [this] { if (!refresh.isActive()) refresh.start(); };
        connect(&watcher, &QFileSystemWatcher::directoryChanged, this, changed);
        connect(&watcher, &QFileSystemWatcher::fileChanged, this, changed);
        connection.online = [this](bool up) {
            connected = up;
            busy = false;
            if (up) read();
        };
        connection.received = [this](QJsonObject result) {
            busy = false;
            if (pending) {
                read();
                return;
            }
            if (result.contains("error") || result["path"] == path)
                Q_EMIT loaded(result);
            // Some editors replace the file atomically, dropping the watch.
            if (watcher.directories().isEmpty() && watcher.files().isEmpty())
                watcher.addPath(path);
        };
        connection.start();
    }

    Q_INVOKABLE void load(int id, const QString &target, bool hidden, const QString &filter) {
        if (target != path) {
            if (!path.isEmpty()) watcher.removePath(path);
            path = target;
            watcher.addPath(path);
        }
        request = {{"op", "read_box"}, {"id", id}, {"hidden", hidden}, {"filter", filter}};
        pending = true;
        read();
    }

    Q_INVOKABLE void copyPath(const QString &text) {
        QGuiApplication::clipboard()->setText(text);
    }

Q_SIGNALS:
    void loaded(QJsonObject result);
};
