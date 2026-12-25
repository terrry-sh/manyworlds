#pragma once

#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QTimer>

// One persistent command channel, one watch, and an independent stream for
// each visible box. A lost stream always starts over with a fresh snapshot.
class Connection : public QObject {
    QLocalSocket socket;
    QTimer retry;
    QJsonObject subscription;

    void open() { socket.connectToServer(socketPath()); }

public:
    static QString socketPath() {
        const auto runtime = qEnvironmentVariable("XDG_RUNTIME_DIR", QDir::homePath() + "/.local/state");
        return qEnvironmentVariable("MW_SOCKET", runtime + "/manyworlds/server.sock");
    }

    std::function<void(QJsonObject)> received;
    std::function<void(bool)> online;

    Connection() {
        retry.setSingleShot(true);
        connect(&retry, &QTimer::timeout, this, &Connection::open);
        connect(&socket, &QLocalSocket::connected, this, [this] {
            retry.stop();
            if (!subscription.isEmpty()) send(subscription);
            if (online) online(true);
        });
        auto lost = [this] {
            if (online) online(false);
            retry.start(900);
        };
        connect(&socket, &QLocalSocket::disconnected, this, lost);
        connect(&socket, &QLocalSocket::errorOccurred, this, lost);
        connect(&socket, &QLocalSocket::readyRead, this, [this] {
            while (socket.canReadLine()) {
                auto message = QJsonDocument::fromJson(socket.readLine()).object();
                if (message["v"].toInt() != 1) {
                    socket.abort();
                    return;
                }
                received(message);
            }
        });
    }

    ~Connection() override { socket.disconnect(this); }

    void start(QJsonObject initial = {}) {
        subscription = initial;
        open();
    }

    bool send(QJsonObject cmd) {
        if (socket.state() != QLocalSocket::ConnectedState) return false;
        cmd["v"] = 1;
        return socket.write(QJsonDocument(cmd).toJson(QJsonDocument::Compact) + '\n') >= 0;
    }
};
