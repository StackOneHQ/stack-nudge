#include "foreground.h"

#import <AppKit/AppKit.h>

static NSRunningApplication *before = nil;

void Foreground::take()
{
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front && front.processIdentifier != NSProcessInfo.processInfo.processIdentifier)
        before = front;
    [NSApp activateIgnoringOtherApps:YES];
}

void Foreground::giveBack()
{
    if (NSApp.isActive)
        [before activateWithOptions:0];
    before = nil;
}
