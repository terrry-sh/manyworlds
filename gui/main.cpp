#include "filereader.h"
#include "terminal.h"
#include "workspace.h"

#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickStyle>

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    app.setApplicationName("Manyworlds");
    QQuickStyle::setStyle("Basic");

    Workspace workspace;
    qmlRegisterSingletonInstance("Manyworlds", 1, 0, "Workspace", &workspace);
    qmlRegisterSingletonType(QUrl("qrc:/Theme.qml"), "Manyworlds", 1, 0, "Theme");
    qmlRegisterType<Terminal>("Manyworlds", 1, 0, "Terminal");
    qmlRegisterType<FileReader>("Manyworlds", 1, 0, "FileReader");
    QQmlApplicationEngine engine;
    engine.load(QUrl("qrc:/Main.qml"));
    if (engine.rootObjects().isEmpty()) return 1;
    workspace.start();
    return app.exec();
}
