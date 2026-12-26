#import <AppKit/AppKit.h>
#include <QWindow>

void configureTitleBar(QWindow *window) {
    NSView *view = reinterpret_cast<NSView *>(window->winId());
    NSWindow *native = view.window;
    if (!(native.styleMask & NSWindowStyleMaskFullSizeContentView)) return;

    // Keep the window name for the Dock, but let QML own the title bar's
    // content and hit targets. AppKit aligns the traffic lights to the toolbar.
    native.titleVisibility = NSWindowTitleHidden;
    native.toolbarStyle = NSWindowToolbarStyleUnifiedCompact;
    native.toolbar = [[[NSToolbar alloc] initWithIdentifier:@"Manyworlds"] autorelease];
}
