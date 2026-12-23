#include "terminal.h"

#include <QApplication>
#include <QBoxLayout>
#include <QInputDialog>
#include <QJsonArray>
#include <QLabel>
#include <QListWidget>
#include <QMainWindow>
#include <QPushButton>
#include <QShortcut>
#include <QSplitter>
#include <QStatusBar>

namespace {
QLabel *label(QString text, QString name = {}) {
    auto *item = new QLabel(text);
    item->setTextFormat(Qt::PlainText);
    item->setObjectName(name);
    item->setMinimumWidth(0);
    item->setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Preferred);
    return item;
}

QPushButton *button(QString text, QString tip, std::function<void()> action) {
    auto *item = new QPushButton(text);
    item->setToolTip(tip);
    item->setCursor(Qt::PointingHandCursor);
    item->setFocusPolicy(Qt::NoFocus);
    QObject::connect(item, &QPushButton::clicked, item, std::move(action));
    return item;
}

class Panel : public QFrame {
    QLabel *status = label({});
    QLabel *message = label({}, "message");
    QWidget *reply = new QWidget;
    QLineEdit *answer = new QLineEdit;
    int token = 0;

public:
    Terminal *terminal;
    Panel(QJsonObject box, Connection &commands) {
        const int id = box["id"].toInt();
        setObjectName("panel");
        auto *layout = new QVBoxLayout(this);
        layout->setContentsMargins(1, 1, 1, 1);
        layout->setSpacing(0);
        auto *header = new QHBoxLayout;
        header->setContentsMargins(12, 6, 6, 6);
        header->addWidget(label(box["name"].toString(), "title"), 1);
        header->addWidget(status);
        auto *close = button("×", "Close box and stop its process", [id, &commands] {
            commands.send({{"op", "close"}, {"id", id}});
        });
        close->setObjectName("close");
        header->addWidget(close);
        layout->addLayout(header);
        message->setWordWrap(true);
        message->setMaximumHeight(120);
        message->setTextInteractionFlags(Qt::TextSelectableByMouse);
        layout->addWidget(message);
        auto *row = new QHBoxLayout(reply);
        answer->setPlaceholderText("Reply to agent");
        auto submit = [this, id, &commands] {
            commands.send({{"op", "answer"}, {"id", id}, {"token", token}, {"text", answer->text()}});
        };
        connect(answer, &QLineEdit::returnPressed, this, submit);
        row->addWidget(answer);
        row->addWidget(button("Send", "Send reply to agent", submit));
        layout->addWidget(reply);
        terminal = new Terminal(id, commands, this);
        layout->addWidget(terminal, 1);
        refresh(box);
    }

    void refresh(QJsonObject box) {
        const auto state = box["status"].toString();
        const auto detail = box["message"].toString();
        const bool running = box["running"].toBool();
        const QString ink = state == "waiting" ? "#ffca81" : state == "failed" ? "#ff8995" :
                            state == "working" ? "#94baff" : state == "done" ? "#75dec2" : "#abb5c7";
        status->setText("●  " + state);
        status->setStyleSheet("font-size: 12px; color:" + ink);
        message->setText(detail);
        message->setVisible(!detail.isEmpty());
        if (token != box["token"].toInt()) answer->clear();
        token = box["token"].toInt();
        reply->setVisible(token != 0);
        terminal->setLive(running);
    }
};

using Group = QPair<QString, QString>;

Group groupOf(const QJsonObject &box) {
    return {box["session"].toString(), box["window"].toString()};
}

class Window : public QMainWindow {
    Connection commands, watch;
    QListWidget *navigation = new QListWidget;
    QLabel *connection = label("Connecting…", "connection");
    QLabel *heading = label("Workspace", "heading");
    QWidget *empty = new QWidget;
    QLabel *emptyTitle = label({}, "heading");
    QLabel *emptyHint = label({}, "hint");
    QSplitter *splitter = new QSplitter;
    QMap<int, Panel *> panels;
    QJsonArray boxes;
    Group current;
    int selectId = 0;
    bool connected = false;

    void create(Group group) {
        if (group.first.isEmpty()) group.first = "Main";
        if (group.second.isEmpty()) group.second = "Terminal";
        QString cwd = QDir::currentPath();
        for (auto value : boxes) {
            auto box = value.toObject();
            if (groupOf(box) == group) cwd = box["cwd"].toString();
        }
        if (!commands.send({{"op", "new"}, {"session", group.first},
                            {"window", group.second}, {"cwd", cwd}}))
            statusBar()->showMessage("Start mw serve to create a box", 5000);
    }

    void newGroup(bool session) {
        QString type = session ? "session" : "window";
        auto name = QInputDialog::getText(this, "New " + type, "Name").trimmed();
        if (!name.isEmpty()) create(session ? Group{name, "Terminal"} : Group{current.first, name});
    }

    void refresh() {
        QMap<Group, QList<QJsonObject>> groups;
        for (const auto &value : boxes) {
            auto box = value.toObject();
            auto group = groupOf(box);
            groups[group].append(box);
            if (box["id"].toInt() == selectId) current = group;
        }
        if (!groups.contains(current)) current = groups.empty() ? Group{} : groups.firstKey();

        QSignalBlocker guard(navigation);
        navigation->clear();
        QString session;
        for (auto it = groups.cbegin(); it != groups.cend(); ++it) {
            const auto &[name, window] = it.key();
            if (name != session) {
                session = name;
                auto *section = new QListWidgetItem(session.toUpper(), navigation);
                section->setFlags(Qt::NoItemFlags);
                auto font = section->font();
                font.setPixelSize(11);
                font.setLetterSpacing(QFont::AbsoluteSpacing, 1.2);
                font.setBold(true);
                section->setFont(font);
                section->setForeground(QColor("#8f9cb2"));
            }
            bool waiting = false;
            for (auto b : it.value()) waiting |= b["status"] == "waiting";
            auto *item = new QListWidgetItem((waiting ? "●  " : "▸  ") + window +
                "   " + QString::number(it.value().size()), navigation);
            if (waiting) item->setForeground(QColor("#ffca81"));
            item->setData(Qt::UserRole, name);
            item->setData(Qt::UserRole + 1, window);
            if (it.key() == current) navigation->setCurrentItem(item);
        }
        const auto visible = groups.value(current);
        QSet<int> ids;
        for (auto box : visible) ids.insert(box["id"].toInt());
        for (int id : panels.keys()) {
            if (!ids.contains(id)) delete panels.take(id);
        }
        bool added = false;
        for (auto box : visible) {
            int id = box["id"].toInt();
            if (!panels.contains(id)) {
                auto *panel = new Panel(box, commands);
                panels[id] = panel;
                splitter->addWidget(panel);
                added = true;
            } else panels[id]->refresh(box);
        }
        if (added) splitter->setSizes(QList<int>(panels.size(), 1000));
        const bool blank = panels.isEmpty();
        splitter->setVisible(!blank);
        empty->setVisible(blank);
        heading->setText(blank ? "Workspace" : current.first + "   /   " + current.second);
        emptyTitle->setText(connected ? "Open your first box" : "Waiting for the server");
        emptyHint->setText(connected ? "Start a shell here, or run mw new from a project directory."
                                     : "Run mw serve in a terminal. Manyworlds will reconnect automatically.");
        if (panels.contains(selectId)) {
            panels[selectId]->terminal->setFocus();
            selectId = 0;
        } else if (added) panels.first()->terminal->setFocus();
    }

public:
    Window() {
        setWindowTitle("Manyworlds");
        resize(1150, 750);
        auto *root = new QWidget;
        setCentralWidget(root);
        auto *layout = new QHBoxLayout(root);
        layout->setContentsMargins(0, 0, 0, 0);
        layout->setSpacing(0);
        auto *sidebar = new QFrame;
        sidebar->setObjectName("sidebar");
        sidebar->setFixedWidth(222);
        auto *side = new QVBoxLayout(sidebar);
        side->setContentsMargins(14, 20, 14, 18);
        side->setSpacing(12);
        side->addWidget(label("◈  Manyworlds", "brand"));
        navigation->setFocusPolicy(Qt::NoFocus);
        navigation->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        side->addWidget(navigation, 1);
        side->addWidget(button("+  New session", "Ctrl+Shift+N", [this] { newGroup(true); }));
        side->addWidget(connection);
        layout->addWidget(sidebar);

        auto *work = new QVBoxLayout;
        work->setContentsMargins(16, 14, 16, 14);
        work->setSpacing(14);
        auto *bar = new QHBoxLayout;
        bar->addWidget(heading, 1);
        bar->addWidget(button("New window", "Ctrl+Shift+T", [this] { newGroup(false); }));
        auto *add = button("+  New box", "Split this window  ·  Ctrl+Shift+D", [this] { create(current); });
        add->setObjectName("add");
        bar->addWidget(add);
        work->addLayout(bar);
        auto *welcome = new QVBoxLayout(empty);
        welcome->setAlignment(Qt::AlignCenter);
        welcome->setSpacing(14);
        emptyTitle->setAlignment(Qt::AlignCenter);
        emptyHint->setWordWrap(true);
        emptyHint->setAlignment(Qt::AlignCenter);
        welcome->addWidget(emptyTitle);
        welcome->addWidget(emptyHint);
        work->addWidget(empty, 1);
        splitter->setChildrenCollapsible(false);
        splitter->setHandleWidth(8);
        work->addWidget(splitter, 1);
        layout->addLayout(work, 1);
        new QShortcut(QKeySequence("Ctrl+Shift+D"), this, [this] { create(current); });
        new QShortcut(QKeySequence("Ctrl+Shift+N"), this, [this] { newGroup(true); });
        new QShortcut(QKeySequence("Ctrl+Shift+T"), this, [this] { newGroup(false); });
        connect(navigation, &QListWidget::itemClicked, this, [this](QListWidgetItem *item) {
            if (!(item->flags() & Qt::ItemIsSelectable)) return;
            current = {item->data(Qt::UserRole).toString(), item->data(Qt::UserRole + 1).toString()};
            QTimer::singleShot(0, this, [this] { refresh(); });
        });
        commands.received = [this](auto response) {
            if (response.contains("error")) statusBar()->showMessage(response["error"].toString(), 5000);
            if (response.contains("id")) {
                selectId = response["id"].toInt();
                refresh();
            }
        };
        watch.online = [this](bool up) {
            connected = up;
            connection->setText(up ? "●  Local server" : "○  Reconnecting…");
            if (!up) {
                boxes = {};
                selectId = 0;
                refresh();
            }
        };
        watch.received = [this](auto response) {
            if (response.contains("boxes")) {
                boxes = response["boxes"].toArray();
                refresh();
            }
        };
        refresh();
        commands.start();
        watch.start({{"op", "watch"}});
    }
};
}

int main(int argc, char **argv) {
    QApplication app(argc, argv);
    app.setApplicationName("Manyworlds");
    app.setStyle("Fusion");
    app.setStyleSheet(R"(
        QMainWindow, QDialog, QInputDialog, QMessageBox { background: #12161e; }
        QLabel, QPushButton, QListWidget, QLineEdit, QStatusBar { color: #e4eaf3; font-size: 14px; }
        QFrame#sidebar { background: #191f2a; border-right: 1px solid #2d3543; }
        QLabel#brand { color: #81e1c5; font-weight: bold; font-size: 19px; padding: 2px 6px; }
        QLabel#connection { color: #81cbb7; font-size: 12px; padding-left: 6px; }
        QLabel#heading { font-size: 17px; font-weight: bold; }
        QLabel#title { font-weight: bold; }
        QLabel#hint, QLabel#message { color: #aebad0; }
        QLabel#message { padding: 2px 12px 10px; }
        QPushButton, QLineEdit { border: 1px solid #394456; background: #252d3b; border-radius: 6px; padding: 8px 13px; }
        QPushButton:hover { background: #334056; }
        QPushButton#add { color: #0e302a; background: #81e1c5; font-weight: bold; border: none; }
        QPushButton#add:hover { background: #a3f0d8; }
        QPushButton#close { color: #aab6ca; background: transparent; border: none; padding: 2px 7px; font-size: 19px; }
        QPushButton#close:hover { background: #643c48; color: white; }
        QListWidget { background: transparent; border: none; }
        QListWidget::item { padding: 10px 8px; border-radius: 6px; }
        QListWidget::item:hover:enabled { background: #232b39; }
        QListWidget::item:selected { background: #303d50; color: #f0f5ff; }
        QFrame#panel { background: #1e2531; border: 1px solid #323c4b; border-radius: 6px; }
        QSplitter::handle:hover { background: #476478; }
    )");
    Window window;
    window.show();
    return app.exec();
}
