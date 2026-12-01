// The statistics panel on macOS: a text field over the game's Metal view, drawn by AppKit, refreshed twice a second
// with the host's numbers (m2_stats_text, apple_bridge.cpp). On iOS the Swift touch overlay shows the same text.
// (DXVK's own HUD is not used: with it MoltenVK 1.4.2 aborts in MVKMTLBufferAllocationPool::returnAllocation.)
#import <Cocoa/Cocoa.h>

extern "C" int m2_stats_text(char* buf, int size);

extern "C" void m2_macos_stats_overlay(void* ns_window) {
    NSWindow* window = (__bridge NSWindow*)ns_window;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSView* content = window.contentView;
        if (!content) return;
        NSTextField* label = [NSTextField labelWithString:@""];
        label.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium];
        label.textColor = NSColor.whiteColor;
        label.drawsBackground = YES;
        label.backgroundColor = [NSColor colorWithWhite:0 alpha:0.55];
        label.maximumNumberOfLines = 0;
        label.hidden = YES;
        label.wantsLayer = YES;
        label.layer.zPosition = 1000;
        [content addSubview:label positioned:NSWindowAbove relativeTo:nil];
        NSTimer* timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer*) {
            char text[512];
            if (m2_stats_text(text, sizeof text) <= 0) return;
            label.stringValue = [NSString stringWithUTF8String:text] ?: @"";
            [label sizeToFit];
            NSRect f = label.frame;
            f.origin = NSMakePoint(8, content.bounds.size.height - f.size.height - 8);
            label.frame = f;
            label.hidden = NO;
            if (label.superview.subviews.lastObject != label) [content addSubview:label positioned:NSWindowAbove relativeTo:nil];
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    });
}
