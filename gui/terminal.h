#pragma once

#include "connection.h"
#include <QWidget>
#include <ghostty/vt.h>

class Terminal : public QWidget {
    int id;
    Connection &commands;
    Connection stream;
    GhosttyTerminal vt = nullptr;
    GhosttyRenderState render = nullptr;
    GhosttyRenderStateRowIterator rows = nullptr;
    GhosttyRenderStateRowCells cells = nullptr;
    GhosttyKeyEncoder encoder = nullptr;
    QTimer fitTimer;
    int cellWidth, cellHeight;
    int anchor = -1, end = -1, columns = 0;
    QPoint press;
    QVector<QString> screen;
    bool live = false;
    QString error;

    void receive(const QJsonObject &message);
    void send(const QByteArray &bytes);
    void copy();
    void paste();
    int position(QPoint point) const;
    void encode(QKeyEvent *event);
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void wheelEvent(QWheelEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void inputMethodEvent(QInputMethodEvent *) override;
    bool event(QEvent *) override;

public:
    Terminal(int id, Connection &commands, QWidget *parent);
    ~Terminal() override;
    void setLive(bool running);
};
