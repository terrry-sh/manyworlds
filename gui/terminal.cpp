#include "terminal.h"

#include <QApplication>
#include <QClipboard>
#include <QFontDatabase>
#include <QKeyEvent>
#include <QMessageBox>
#include <QPainter>

namespace {
constexpr int pad = 10;

QColor color(GhosttyColorRgb c) { return QColor(c.r, c.g, c.b); }

GhosttyKey keyFor(int key) {
    if (key >= Qt::Key_A && key <= Qt::Key_Z) return GhosttyKey(GHOSTTY_KEY_A + key - Qt::Key_A);
    if (key >= Qt::Key_0 && key <= Qt::Key_9) return GhosttyKey(GHOSTTY_KEY_DIGIT_0 + key - Qt::Key_0);
    if (key >= Qt::Key_F1 && key <= Qt::Key_F24) return GhosttyKey(GHOSTTY_KEY_F1 + key - Qt::Key_F1);
    switch (key) {
    case Qt::Key_Left: return GHOSTTY_KEY_ARROW_LEFT;
    case Qt::Key_Right: return GHOSTTY_KEY_ARROW_RIGHT;
    case Qt::Key_Up: return GHOSTTY_KEY_ARROW_UP;
    case Qt::Key_Down: return GHOSTTY_KEY_ARROW_DOWN;
    case Qt::Key_Home: return GHOSTTY_KEY_HOME;
    case Qt::Key_End: return GHOSTTY_KEY_END;
    case Qt::Key_PageUp: return GHOSTTY_KEY_PAGE_UP;
    case Qt::Key_PageDown: return GHOSTTY_KEY_PAGE_DOWN;
    case Qt::Key_Insert: return GHOSTTY_KEY_INSERT;
    case Qt::Key_Delete: return GHOSTTY_KEY_DELETE;
    case Qt::Key_Return:
    case Qt::Key_Enter: return GHOSTTY_KEY_ENTER;
    case Qt::Key_Tab:
    case Qt::Key_Backtab: return GHOSTTY_KEY_TAB;
    case Qt::Key_Backspace: return GHOSTTY_KEY_BACKSPACE;
    case Qt::Key_Escape: return GHOSTTY_KEY_ESCAPE;
    case Qt::Key_Space: return GHOSTTY_KEY_SPACE;
    case Qt::Key_BracketLeft: return GHOSTTY_KEY_BRACKET_LEFT;
    case Qt::Key_BracketRight: return GHOSTTY_KEY_BRACKET_RIGHT;
    case Qt::Key_Backslash: return GHOSTTY_KEY_BACKSLASH;
    case Qt::Key_Minus: return GHOSTTY_KEY_MINUS;
    case Qt::Key_Slash: return GHOSTTY_KEY_SLASH;
    default: return GHOSTTY_KEY_UNIDENTIFIED;
    }
}
}

Terminal::Terminal(int id, Connection &commands, QWidget *parent)
    : QWidget(parent), id(id), commands(commands) {
    setFocusPolicy(Qt::StrongFocus);
    setAttribute(Qt::WA_InputMethodEnabled);
    setCursor(Qt::IBeamCursor);
    QFont face = QFontDatabase::systemFont(QFontDatabase::FixedFont);
    face.setStyleHint(QFont::Monospace);
    face.setPixelSize(15);
    setFont(face);
    cellWidth = fontMetrics().horizontalAdvance('M');
    cellHeight = fontMetrics().height() + 2;
    setMinimumSize(140, 90);
    if (ghostty_render_state_new(nullptr, &render) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_iterator_new(nullptr, &rows) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_cells_new(nullptr, &cells) != GHOSTTY_SUCCESS ||
        ghostty_key_encoder_new(nullptr, &encoder) != GHOSTTY_SUCCESS)
        qFatal("Could not initialize libghostty-vt");

    fitTimer.setSingleShot(true);
    connect(&fitTimer, &QTimer::timeout, this, [this] {
        if (!live || !vt || !isVisible()) return;
        this->commands.send({{"op", "resize"}, {"id", this->id},
                             {"cols", qBound(2, (width() - pad * 2) / cellWidth, 500)},
                             {"rows", qBound(1, (height() - pad * 2) / cellHeight, 300)}});
    });
    stream.received = [this](auto message) { receive(message); };
    stream.online = [this](bool online) {
        if (!online) {
            error = "Reconnecting…";
            update();
        }
    };
    stream.start({{"op", "attach"}, {"id", id}});
}

Terminal::~Terminal() {
    ghostty_key_encoder_free(encoder);
    ghostty_render_state_row_cells_free(cells);
    ghostty_render_state_row_iterator_free(rows);
    ghostty_render_state_free(render);
    if (vt) ghostty_terminal_free(vt);
}

void Terminal::setLive(bool running) {
    if (running && !live) fitTimer.start(40);
    live = running;
    update();
}

void Terminal::receive(const QJsonObject &message) {
    auto event = message["event"].toString();
    auto data = QByteArray::fromBase64(message["data"].toString().toLatin1());
    const auto *bytes = reinterpret_cast<const uint8_t *>(data.constData());
    if (event == "snapshot") {
        GhosttySnapshotDecoder decoder = nullptr;
        GhosttyTerminal next = nullptr;
        if (ghostty_snapshot_decoder_new_buf(nullptr, &decoder, bytes, data.size()) == GHOSTTY_SUCCESS) {
            ghostty_snapshot_decoder_decode(decoder, &next);
            ghostty_snapshot_decoder_free(decoder);
        }
        if (!next) {
            error = "Could not restore the libghostty snapshot";
        } else {
            if (vt) ghostty_terminal_free(vt);
            vt = next;
            error.clear();
            anchor = -1;
            fitTimer.start(40);
        }
    } else if (event == "output" && vt) {
        ghostty_terminal_vt_write(vt, bytes, data.size());
    } else if (event == "resize" && vt) {
        anchor = -1;
        ghostty_terminal_resize(vt, message["cols"].toInt(), message["rows"].toInt(), 0, 0);
    } else if (message.contains("error")) {
        error = message["error"].toString();
    }
    update();
}

void Terminal::paintEvent(QPaintEvent *) {
    QPainter painter(this);
    if (!vt || !error.isEmpty() || ghostty_render_state_update(render, vt) != GHOSTTY_SUCCESS) {
        painter.fillRect(rect(), QColor("#11151c"));
        painter.setPen(QColor("#b3bdca"));
        painter.drawText(rect(), Qt::AlignCenter, error.isEmpty() ? "Connecting…" : error);
        return;
    }
    GhosttyRenderStateCursor cursor = GHOSTTY_INIT_SIZED(GhosttyRenderStateCursor);
    GhosttyRenderStateColors colors = GHOSTTY_INIT_SIZED(GhosttyRenderStateColors);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rows);
    const auto base = color(colors.background);
    painter.fillRect(rect(), base);
    screen.clear();
    int y = 0;
    while (ghostty_render_state_row_iterator_next(rows)) {
        ghostty_render_state_row_get(rows, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cells);
        int x = 0;
        while (ghostty_render_state_row_cells_next(cells)) {
            GhosttyStyle style{};
            GhosttyColorRgb fg = colors.foreground, bg = colors.background;
            ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
            ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg);
            ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg);
            QColor ink = color(fg), paper = color(bg);
            if (style.flags & GHOSTTY_STYLE_FLAG_INVERSE) std::swap(ink, paper);
            if (style.flags & GHOSTTY_STYLE_FLAG_FAINT) ink.setAlpha(150);
            if (anchor >= 0 && screen.size() >= qMin(anchor, end) && screen.size() <= qMax(anchor, end))
                paper = QColor("#34517d");
            QRect cell(pad + x * cellWidth, pad + y * cellHeight, cellWidth, cellHeight);
            if (paper != base) painter.fillRect(cell, paper);
            uint8_t utf8[256];
            GhosttyBuffer buf{utf8, sizeof(utf8), 0};
            auto result = ghostty_render_state_row_cells_get(cells,
                GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf);
            QString text;
            if (result == GHOSTTY_SUCCESS && buf.len && !(style.flags & GHOSTTY_STYLE_FLAG_INVISIBLE)) {
                text = QString::fromUtf8(reinterpret_cast<char *>(utf8), buf.len);
                QFont face = font();
                face.setBold(style.flags & GHOSTTY_STYLE_FLAG_BOLD);
                face.setItalic(style.flags & GHOSTTY_STYLE_FLAG_ITALIC);
                face.setUnderline(GHOSTTY_STYLE_UNDERLINE(style));
                face.setStrikeOut(style.flags & GHOSTTY_STYLE_FLAG_STRIKETHROUGH);
                painter.setFont(face);
                painter.setPen(ink);
                painter.drawText(cell.left(), cell.top() + fontMetrics().ascent() + 1, text);
            }
            screen.append(text.isEmpty() ? " " : text);
            ++x;
        }
        columns = x;
        ++y;
    }
    if (live && cursor.visible && cursor.viewport_has_value) {
        QRect caret(pad + cursor.viewport_x * cellWidth, pad + cursor.viewport_y * cellHeight,
                    cellWidth, cellHeight);
        QColor accent("#70dfc1");
        if (!hasFocus() || cursor.visual_style == GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW) {
            painter.setPen(accent);
            painter.drawRect(caret.adjusted(0, 0, -1, -1));
        } else {
            if (cursor.visual_style == GHOSTTY_CURSOR_STYLE_BAR) caret.setWidth(2);
            else if (cursor.visual_style == GHOSTTY_CURSOR_STYLE_UNDERLINE) caret.setTop(caret.bottom() - 1);
            else accent.setAlpha(145);
            painter.fillRect(caret, accent);
        }
    }
    ghostty_render_state_clean(render);
}

void Terminal::resizeEvent(QResizeEvent *) { fitTimer.start(40); }

void Terminal::wheelEvent(QWheelEvent *event) {
    if (!vt) return;
    GhosttyTerminalScrollViewport scroll{};
    scroll.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA;
    scroll.value.delta = -event->angleDelta().y() / 30;
    ghostty_terminal_scroll_viewport(vt, scroll);
    anchor = -1;
    update();
}

int Terminal::position(QPoint point) const {
    if (!columns || screen.isEmpty()) return -1;
    int x = qBound(0, (point.x() - pad) / cellWidth, columns - 1);
    int y = qBound(0, (point.y() - pad) / cellHeight, int(screen.size() / columns) - 1);
    return y * columns + x;
}

void Terminal::mousePressEvent(QMouseEvent *event) {
    anchor = -1;
    press = event->pos();
    if (event->button() == Qt::RightButton) paste();
    update();
}

void Terminal::mouseMoveEvent(QMouseEvent *event) {
    if (event->buttons() & Qt::LeftButton) {
        if (anchor < 0) anchor = position(press);
        end = position(event->pos());
        update();
    }
}

void Terminal::copy() {
    if (anchor < 0 || !columns) return;
    QString text;
    for (int i = qMin(anchor, end); i <= qMax(anchor, end) && i < screen.size(); ++i) {
        if (i > qMin(anchor, end) && i % columns == 0) {
            while (text.endsWith(' ')) text.chop(1);
            text += '\n';
        }
        text += screen[i];
    }
    QApplication::clipboard()->setText(text);
}

void Terminal::paste() {
    if (!vt || !live) return;
    auto data = QApplication::clipboard()->text().toUtf8();
    GhosttyTerminalModeConfig bracketed{GHOSTTY_MODE_BRACKETED_PASTE, false};
    ghostty_terminal_get(vt, GHOSTTY_TERMINAL_DATA_MODE, &bracketed);
    if (bracketed.value && !data.contains('\x1b')) data = "\x1b[200~" + data + "\x1b[201~";
    else if (!ghostty_paste_is_safe(data.constData(), data.size()) &&
             QMessageBox::question(this, "Paste", "Paste text containing control characters or newlines?")
                 != QMessageBox::Yes) return;
    send(data);
}

void Terminal::send(const QByteArray &data) {
    if (!vt || !live || data.isEmpty() || !error.isEmpty()) return;
    anchor = -1;
    ghostty_terminal_scroll_viewport(vt, {GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM, {}});
    for (qsizetype i = 0; i < data.size(); i += 32768) {
        commands.send({{"op", "input"}, {"id", id},
                       {"data", QString::fromLatin1(data.mid(i, 32768).toBase64())}});
    }
    update();
}

void Terminal::encode(QKeyEvent *event) {
    if (!vt) return;
    GhosttyKeyEvent key = nullptr;
    if (ghostty_key_event_new(nullptr, &key) != GHOSTTY_SUCCESS) return;
    const auto mods = event->modifiers();
    GhosttyMods flags = 0;
    if (mods & Qt::ShiftModifier) flags |= GHOSTTY_MODS_SHIFT;
    if (mods & Qt::ControlModifier) flags |= GHOSTTY_MODS_CTRL;
    if (mods & Qt::AltModifier) flags |= GHOSTTY_MODS_ALT;
    if (mods & Qt::MetaModifier) flags |= GHOSTTY_MODS_SUPER;
    ghostty_key_encoder_set_from_terminal(encoder, vt);
    ghostty_key_event_set_key(key, keyFor(event->key()));
    ghostty_key_event_set_mods(key, flags);
    ghostty_key_event_set_action(key, event->type() == QEvent::KeyRelease ? GHOSTTY_KEY_ACTION_RELEASE :
        event->isAutoRepeat() ? GHOSTTY_KEY_ACTION_REPEAT : GHOSTTY_KEY_ACTION_PRESS);
    if (event->key() >= 32 && event->key() < 127)
        ghostty_key_event_set_unshifted_codepoint(key, QChar(event->key()).toLower().unicode());
    auto text = event->text().toUtf8();
    if (!text.isEmpty() && uint8_t(text[0]) >= 32 && text[0] != 127)
        ghostty_key_event_set_utf8(key, {reinterpret_cast<const uint8_t *>(text.constData()), size_t(text.size())});
    uint8_t bytes[512];
    size_t n = 0;
    if (ghostty_key_encoder_encode(encoder, key, bytes, sizeof(bytes), &n) == GHOSTTY_SUCCESS && n)
        send(QByteArray(reinterpret_cast<const char *>(bytes), n));
    ghostty_key_event_free(key);
}

void Terminal::inputMethodEvent(QInputMethodEvent *event) { send(event->commitString().toUtf8()); }

bool Terminal::event(QEvent *event) {
    if (event->type() == QEvent::FocusIn || event->type() == QEvent::FocusOut) update();
    if (event->type() == QEvent::KeyPress || event->type() == QEvent::KeyRelease) {
        auto *key = static_cast<QKeyEvent *>(event);
        if (key->modifiers() == (Qt::ControlModifier | Qt::ShiftModifier) &&
            (key->key() == Qt::Key_C || key->key() == Qt::Key_V)) {
            if (event->type() == QEvent::KeyPress) key->key() == Qt::Key_C ? copy() : paste();
        } else encode(key);
        return true; // In particular, Tab belongs to the PTY.
    }
    return QWidget::event(event);
}
