#include "chatformat.h"
#include "chatstream.h"
#include "filereader.h"
#include "terminal.h"
#include "workspace.h"

#include <QGuiApplication>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QWindow>

#ifdef Q_OS_MACOS
void configureTitleBar(QWindow *window);

static void startLocalServer() {
    // The bundle runs the same per-user server as the CLI. An explicit
    // socket is managed by its caller, never started by the desktop.
    if (qEnvironmentVariableIsSet("MW_SOCKET")) return;
    const QString helper = QCoreApplication::applicationDirPath() + "/mw";
    if (!QFileInfo::exists(helper)) return;
    QLocalSocket probe;
    probe.connectToServer(Connection::socketPath());
    if (probe.waitForConnected(150)) return;
    QProcess server;
    server.setProgram(helper);
    server.setArguments({"serve"});
    server.setWorkingDirectory(QDir::homePath());
    auto env = QProcessEnvironment::systemEnvironment();
    env.insert("PATH", QCoreApplication::applicationDirPath() + ":" + env.value("PATH"));
    if (!env.contains("SHELL")) env.insert("SHELL", "/bin/zsh");
    server.setProcessEnvironment(env);
    server.setStandardOutputFile(QProcess::nullDevice());
    server.setStandardErrorFile(QProcess::nullDevice());
    if (!server.startDetached()) qWarning() << server.errorString();
}
#endif

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    app.setApplicationName("Manyworlds");
    QQuickStyle::setStyle("Basic");
#ifdef Q_OS_MACOS
    if (QDir::currentPath() == "/") QDir::setCurrent(QDir::homePath());
    startLocalServer();
#endif

    Workspace workspace;
    ChatFormat chatFormat;
    qmlRegisterSingletonInstance("Manyworlds", 1, 0, "ChatFormat", &chatFormat);
    qmlRegisterSingletonInstance("Manyworlds", 1, 0, "Workspace", &workspace);
    qmlRegisterSingletonType(QUrl("qrc:/Theme.qml"), "Manyworlds", 1, 0, "Theme");
    qmlRegisterType<Terminal>("Manyworlds", 1, 0, "Terminal");
    qmlRegisterType<FileReader>("Manyworlds", 1, 0, "FileReader");
    qmlRegisterType<ChatStream>("Manyworlds", 1, 0, "ChatStream");
    QQmlApplicationEngine engine;
    engine.load(QUrl("qrc:/Main.qml"));
    if (engine.rootObjects().isEmpty()) return 1;
#ifdef Q_OS_MACOS
    // Only Cocoa window IDs are NSView pointers (e.g. not the offscreen platform).
    if (auto *window = qobject_cast<QWindow *>(engine.rootObjects().first());
        window && app.platformName() == "cocoa")
        configureTitleBar(window);
#endif
    workspace.start();
    return app.exec();
}
