#include "workspace.h"
#include <QProcess>

namespace {
using Group = QPair<QString, QString>;
Group groupOf(const QJsonObject &box) {
    return {box["session"].toString(), box["window"].toString()};
}
int idOf(const QJsonObject &box) { return box["id"].toInt(); }
// Keep a linked preview beside its browser even when another shell was
// added in between. The key stays stable if the browser is later closed.
qint64 positionOf(const QJsonObject &box) {
    const int owner = box["source"].toInt();
    return owner ? 2LL * owner + 1 : 2LL * idOf(box);
}
}

void Workspace::start() {
    commands.received = [this](const QJsonObject &reply) {
        if (reply.contains("error")) Q_EMIT error(reply["error"].toString());
        if (reply.contains("id")) {
            // The new-box response and its watch update can arrive in either order.
            pendingId = reply["id"].toInt();
            refresh();
        }
    };
    commands.online = [this](bool up) {
        connected = up;
        Q_EMIT onlineChanged();
    };
    watch.online = [this](bool up) {
        if (up) return; // Wait for the first complete workspace snapshot.
        watching = false;
        pendingId = 0;
        all = {};
        refresh();
        Q_EMIT onlineChanged();
    };
    watch.received = [this](const QJsonObject &reply) {
        if (!reply["boxes"].isArray()) {
            Q_EMIT error(reply["error"].toString());
            return;
        }
        all = reply["boxes"].toArray();
        if (!watching) {
            watching = true;
            Q_EMIT onlineChanged();
        }
        refresh();
    };
    commands.start();
    watch.start({{"op", "watch"}});
}

int Workspace::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : visible.size();
}

QHash<int, QByteArray> Workspace::roleNames() const {
    return {{Qt::UserRole, "boxId"}, {Qt::UserRole + 1, "info"}};
}

QVariant Workspace::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() >= visible.size()) return {};
    const auto &box = visible.at(index.row());
    if (role == Qt::UserRole) return idOf(box);
    if (role == Qt::UserRole + 1) return box.toVariantMap();
    return {};
}

void Workspace::send(const QJsonObject &command) {
    if (!online() || !commands.send(command)) Q_EMIT error("Disconnected from mw serve");
}

void Workspace::create(QString session, QString window, QString cwd) {
    if (session.isEmpty()) session = "Main";
    if (window.isEmpty()) window = "Terminal";
    if (cwd.isEmpty()) cwd = QDir::currentPath();
    send({{"op", "new"}, {"session", session}, {"window", window}, {"cwd", cwd}});
}

void Workspace::browse(QString cwd) {
    send({{"op", "files"}, {"session", session().isEmpty() ? "Main" : session()},
          {"window", windowName().isEmpty() ? "Terminal" : windowName()},
          {"path", cwd.isEmpty() ? QDir::currentPath() : cwd}});
}

void Workspace::startChat(const QString &command, const QString &cwd) {
    const auto argv = QProcess::splitCommand(command);
    if (argv.isEmpty()) return;
    send({{"op", "acp"}, {"session", session().isEmpty() ? "Main" : session()},
          {"window", windowName().isEmpty() ? "Chat" : windowName()},
          {"cwd", cwd}, {"argv", QJsonArray::fromStringList(argv)}});
}

QString Workspace::displayPath(const QString &path) const {
    const auto home = QDir::homePath();
    if (path == home || path.startsWith(home + '/')) return "~" + path.mid(home.size());
    return path;
}

void Workspace::selectBox(int id) {
    pendingId = id;
    refresh();
}

void Workspace::refresh() {
    QMap<Group, QList<QJsonObject>> byWindow;
    QVariantList nextGroups, nextWaiting;
    int focus = 0;
    for (const auto &value : all) {
        auto box = value.toObject();
        auto group = groupOf(box);
        byWindow[group].append(box);
        if (box["status"] == "waiting") nextWaiting.append(box.toVariantMap());
        if (idOf(box) == pendingId) {
            current = group;
            focus = pendingId;
            pendingId = 0;
        }
    }
    if (!byWindow.contains(current)) current = byWindow.isEmpty() ? Group{} : byWindow.firstKey();
    QString lastSession;
    for (auto it = byWindow.cbegin(); it != byWindow.cend(); ++it) {
        const auto &first = it.value().first();
        nextGroups.append(QVariantMap{{"session", it.key().first}, {"name", it.key().second},
            {"firstInSession", it.key().first != lastSession},
            {"cwd", displayPath(first["cwd"].toString())}, {"kind", first["kind"].toString()},
            {"status", first["status"].toString()},
            {"id", idOf(it.value().first())}, {"count", it.value().size()},
            {"selected", it.key() == current}});
        lastSession = it.key().first;
    }
    auto next = byWindow.value(current);
    // Delegate identity follows the server's ID order, independent of placement.
    syncRows(next);
    QVariantList tiles;
    for (const auto &box : next) {
        tiles.append(QVariantMap{{"id", idOf(box)}, {"path", box["tile"].toString()},
            {"column", box["column"].toInteger(positionOf(box))}});
    }
    if (tiles != placements) {
        placements = tiles;
        Q_EMIT tilesChanged();
    }
    if (groups != nextGroups || waiting != nextWaiting) {
        groups = nextGroups;
        waiting = nextWaiting;
        Q_EMIT navigationChanged();
    }
    if (focus) Q_EMIT focusRequested(focus);
}

void Workspace::syncRows(const QList<QJsonObject> &next) {
    // Keep unaffected delegates alive: a status change must not discard a
    // reply draft or reattach a PTY.
    int row = 0;
    while (row < visible.size() || row < next.size()) {
        if (row == next.size() ||
            (row < visible.size() && idOf(visible[row]) < idOf(next[row]))) {
            beginRemoveRows({}, row, row);
            visible.removeAt(row);
            endRemoveRows();
            continue;
        }
        if (row == visible.size() || idOf(next[row]) < idOf(visible[row])) {
            beginInsertRows({}, row, row);
            visible.insert(row, next[row]);
            endInsertRows();
        } else if (visible[row] != next[row]) {
            visible[row] = next[row];
            Q_EMIT dataChanged(index(row), index(row), {Qt::UserRole + 1});
        }
        ++row;
    }
}
