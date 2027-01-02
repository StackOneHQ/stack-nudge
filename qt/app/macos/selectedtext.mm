#include "selectedtext.h"

#include <QElapsedTimer>
#include <QTimer>

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

#include <memory>

namespace {

QString askApp()
{
    const AXUIElementRef system = AXUIElementCreateSystemWide();
    CFTypeRef focused = nullptr;
    CFTypeRef text = nullptr;
    QString selected;
    if (AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute, &focused) == kAXErrorSuccess && focused
        && AXUIElementCopyAttributeValue(static_cast<AXUIElementRef>(focused), kAXSelectedTextAttribute, &text) == kAXErrorSuccess
        && text && CFGetTypeID(text) == CFStringGetTypeID())
        selected = QString::fromCFString(static_cast<CFStringRef>(text));
    if (text)
        CFRelease(text);
    if (focused)
        CFRelease(focused);
    CFRelease(system);
    return selected;
}

void pressCopy()
{
    constexpr CGKeyCode keyC = 8;
    const CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    for (const bool down : {true, false}) {
        const CGEventRef key = CGEventCreateKeyboardEvent(source, keyC, down);
        CGEventSetFlags(key, kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap, key);
        CFRelease(key);
    }
    CFRelease(source);
}

// Everything on the clipboard, pictures included.
NSArray<NSPasteboardItem *> *copyOf(NSPasteboard *clipboard)
{
    NSMutableArray<NSPasteboardItem *> *items = [NSMutableArray array];
    for (NSPasteboardItem *item in clipboard.pasteboardItems) {
        NSPasteboardItem *kept = [[NSPasteboardItem alloc] init];
        for (NSPasteboardType type in item.types) {
            if (NSData *data = [item dataForType:type])
                [kept setData:data forType:type];
        }
        [items addObject:kept];
    }
    return items;
}

}

void SelectedText::read(QObject *context, std::function<void(const QString &)> done)
{
    // Both ways need it. This asks for it the first time.
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    if (!AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options)) {
        done({});
        return;
    }
    if (const QString selected = askApp().trimmed(); !selected.isEmpty()) {
        done(selected);
        return;
    }
    NSPasteboard *clipboard = NSPasteboard.generalPasteboard;
    NSArray<NSPasteboardItem *> *kept = copyOf(clipboard);
    const NSInteger count = clipboard.changeCount;
    pressCopy();
    auto *poll = new QTimer(context);
    const auto clock = std::make_shared<QElapsedTimer>();
    clock->start();
    QObject::connect(poll, &QTimer::timeout, context, [=] {
        const bool copied = clipboard.changeCount != count;
        if (!copied && clock->elapsed() < 400)
            return;
        poll->stop();
        poll->deleteLater();
        QString text;
        if (copied) {
            text = QString::fromNSString([clipboard stringForType:NSPasteboardTypeString]).trimmed();
            [clipboard clearContents];
            [clipboard writeObjects:kept];
        }
        done(text);
    });
    poll->start(15);
}
