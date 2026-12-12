#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#import "../Playhead.h"

// Public Workflow Extension interfaces used by the local FCP build.
@protocol FCPXTimelineObserver <NSObject>
@optional
- (void)playheadTimeChanged;
- (void)activeSequenceChanged;
- (void)sequenceTimeRangeChanged;
@end
@protocol VSRTimeline <NSObject>
- (CMTime)playheadTime;
- (void)addTimelineObserver:(id<FCPXTimelineObserver>)observer;
- (void)removeTimelineObserver:(id<FCPXTimelineObserver>)observer;
@end
@protocol VSRHost <NSObject>
- (id<VSRTimeline>)timeline;
@end
extern id<VSRHost> ProExtensionHostSingleton(void);

@interface VSRPlayheadObserver : NSViewController <FCPXTimelineObserver>
@end
@implementation VSRPlayheadObserver {
    id<VSRTimeline> _timeline;
    NSTextField *_title, *_counts, *_time;
    int _events, _matches;
    NSUInteger _count, _hits;
    uint64_t _lastHit;
    NSTimer *_timer;
}
- (void)loadView {
    _events = _matches = -1;
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,320,146)];
    _title = [NSTextField labelWithString:@"VSR  ·  Playhead"];
    _title.font = [NSFont boldSystemFontOfSize:18];
    _counts = [NSTextField labelWithString:@"Waiting for timeline"];
    _time = [NSTextField labelWithString:@"Move the playhead"];
    _time.textColor = NSColor.secondaryLabelColor;
    NSStackView *s = [NSStackView stackViewWithViews:@[_title,_counts,_time]];
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    s.spacing = 10;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:18],
        [s.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]]];
}
- (void)viewDidAppear {
    [super viewDidAppear];
    if (_timeline) return;
    _events = VSRChannel(0);
    _matches = VSRChannel(1);
    _timeline = [ProExtensionHostSingleton() timeline];
    if (!_timeline || !VSRWrite(_events,0) || _matches < 0) {
        _counts.stringValue = @"Timeline or signal unavailable";
        return;
    }
    _lastHit = VSRRead(_matches);
    [_timeline addTimelineObserver:self];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        [weakSelf refresh];
    }];
    [self refresh];
}
- (void)refresh {
    uint64_t hit = VSRRead(_matches);
    if (hit && hit != _lastHit) { _hits++; _lastHit = hit; }
    _counts.stringValue = [NSString stringWithFormat:@"Callbacks   %lu     Matches   %lu", (unsigned long)_count, (unsigned long)_hits];
}
- (void)activeSequenceChanged { VSRWrite(_events,0); }
- (void)playheadTimeChanged {
    uint64_t now = VSRNow();
    CMTime time = [_timeline playheadTime];
    double seconds = CMTimeGetSeconds(time);
    uint64_t event = CMTIME_IS_NUMERIC(time) ? VSREvent(seconds, now) : 0;
    BOOL sent = VSRWrite(_events,event);
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_count++;
        self->_time.stringValue = !sent ? @"Signal unavailable" : !event ? @"Invalid time" :
            [NSString stringWithFormat:@"Last position   %.3f s", seconds];
        [self refresh];
    });
}
- (void)viewWillDisappear {
    [_timer invalidate]; _timer = nil;
    [_timeline removeTimelineObserver:self];
    _timeline = nil;
    VSRWrite(_events,0);
    if (_events >= 0) notify_cancel(_events);
    if (_matches >= 0) notify_cancel(_matches);
    _events = _matches = -1;
    [super viewWillDisappear];
}
@end
