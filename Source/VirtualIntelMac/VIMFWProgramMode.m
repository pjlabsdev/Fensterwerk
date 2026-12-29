#import "VIMFWProgramMode.h"
#import <QuartzCore/QuartzCore.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#import "VIMAlerts.h"
#import "VIMFWPrograms.h"
#import "VIMFensterwerk.h"
#import "VIMLocalization.h"
#import "VIMMachine.h"
#import "VIMMetalView.h"
#import "VIMQMPConnection.h"
#import "VIMSession.h"

NSString *const VIMFWProgramWindowsKey = @"ProgramWindowsEnabled";
NSString *const VIMFWProgramLaunchExtension = @"fwprogramm";
BOOL VIMFWSupportsPrograms(VIMMachine *machine) { return [@[@"win10", @"win11"] containsObject:machine.configuration[@"Guest"] ?: @""]; }

#pragma mark - Verbindung
// Liest und schreibt auf einer eigenen Warteschlange und meldet auf dem Hauptthread. QEMU haelt den Anschluss offen, solange die VM laeuft.
@interface VIMFWProgramLink : NSObject
@property(copy) void (^received)(NSDictionary *message);
@end
@implementation VIMFWProgramLink { NSString *_path; dispatch_queue_t _queue; dispatch_source_t _source; NSMutableData *_input; NSMutableData *_output; dispatch_source_t _writable; int _fd; BOOL _closed; }
- (instancetype)initWithPath:(NSString *)path {
    if ((self = [super init])) { _path = [path copy]; _fd = -1; _input = [NSMutableData data]; _output = [NSMutableData data]; _queue = dispatch_queue_create("dev.pjlabs.fensterwerk.programme", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0)); }
    return self;
}
- (void)open { dispatch_async(_queue, ^{ [self connect]; }); }
- (void)connect {
    if (_closed || _fd >= 0) return;
    struct sockaddr_un a = {.sun_family = AF_UNIX}; const char *path = _path.fileSystemRepresentation;
    int fd = strlen(path) < sizeof(a.sun_path) ? socket(AF_UNIX, SOCK_STREAM, 0) : -1;
    if (fd >= 0) { strlcpy(a.sun_path, path, sizeof(a.sun_path)); if (connect(fd, (struct sockaddr *)&a, sizeof(a))) { close(fd); fd = -1; } }
    if (fd < 0) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), _queue, ^{ [self connect]; }); return; }
    int one = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)); fcntl(fd, F_SETFL, O_NONBLOCK); fcntl(fd, F_SETFD, FD_CLOEXEC);
    _fd = fd; _input.length = 0;
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, _queue);
    dispatch_source_set_event_handler(_source, ^{ [self readable]; });
    dispatch_source_set_cancel_handler(_source, ^{ close(fd); });
    dispatch_resume(_source); [self flush];
}
- (void)readable {
    char bytes[65536]; ssize_t n = read(_fd, bytes, sizeof(bytes));
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
    if (n <= 0) { [self drop]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), _queue, ^{ [self connect]; }); return; }
    for (NSData *line in VIMFWProgramsLines(_input, [NSData dataWithBytes:bytes length:n])) {
        NSDictionary *message = VIMFWProgramsMessage(line);
        if (message) dispatch_async(dispatch_get_main_queue(), ^{ if (self.received) self.received(message); });
    }
}
- (void)drop {
    if (_writable) { dispatch_source_cancel(_writable); _writable = nil; }
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    _fd = -1; _output.length = 0;
}
- (void)send:(NSDictionary *)message {
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:message options:0 error:nil] mutableCopy]; [line appendBytes:"\n" length:1];
    // Antwortet Windows nicht, sammelt sich nichts an.
    dispatch_async(_queue, ^{ if (self->_fd < 0 || self->_output.length > 65536) return; [self->_output appendData:line]; [self flush]; });
}
- (void)flush {
    while (_output.length && _fd >= 0) {
        ssize_t n = write(_fd, _output.bytes, _output.length);
        if (n > 0) { [_output replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0]; continue; }
        if (errno == EINTR) continue;
        if (errno != EAGAIN || _writable) return;
        _writable = dispatch_source_create(DISPATCH_SOURCE_TYPE_WRITE, _fd, 0, _queue);
        dispatch_source_set_event_handler(_writable, ^{ if (self->_writable) { dispatch_source_cancel(self->_writable); self->_writable = nil; } [self flush]; });
        dispatch_resume(_writable); return;
    }
}
- (void)close { self.received = nil; dispatch_async(_queue, ^{ self->_closed = YES; [self drop]; }); }
@end

#pragma mark - Ein Windows-Fenster
@class VIMFWProgramMode;
@interface VIMFWProgramView : NSView
@property(weak) VIMFWProgramMode *mode;
@property CALayer *picture;
@end
@interface VIMFWProgramWindow : NSWindow
@property NSNumber *identifier_;
@property NSDictionary *entry;
@property BOOL placing, minimizing;
@property NSDate *restoring, *sized;
@property(readonly) VIMFWProgramView *view;
@end

@interface VIMFWProgramMode () <NSWindowDelegate, NSMenuDelegate>
@property VIMMachine *machine;
@property VIMMetalView *view;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL split;
@property BOOL preparing;
@property BOOL secure, ready, installing, started;
@property(nonatomic) NSArray<NSDictionary *> *programs;
- (void)pointer:(NSEvent *)event;
- (void)button:(NSString *)button event:(NSEvent *)event down:(BOOL)down;
- (void)wheel:(NSEvent *)event;
- (NSCursor *)cursor;
@end

@implementation VIMFWProgramView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES; self.layer.masksToBounds = YES; self.layer.backgroundColor = NSColor.windowBackgroundColor.CGColor;
        _picture = [CALayer layer]; _picture.contentsGravity = kCAGravityResize; _picture.opaque = YES; [self.layer addSublayer:_picture];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
    }
    return self;
}
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)cursorUpdate:(NSEvent *)event { [self.mode.cursor set]; }
- (void)mouseEntered:(NSEvent *)event { [self.mode.cursor set]; }
- (void)mouseExited:(NSEvent *)event { [NSCursor.arrowCursor set]; }
- (void)mouseMoved:(NSEvent *)event { [self.mode pointer:event]; }
- (void)mouseDragged:(NSEvent *)event { [self.mode pointer:event]; }
- (void)rightMouseDragged:(NSEvent *)event { [self.mode pointer:event]; }
- (void)otherMouseDragged:(NSEvent *)event { [self.mode pointer:event]; }
- (void)mouseDown:(NSEvent *)event { [self.mode button:@"left" event:event down:YES]; }
- (void)mouseUp:(NSEvent *)event { [self.mode button:@"left" event:event down:NO]; }
- (void)rightMouseDown:(NSEvent *)event { [self.mode button:@"right" event:event down:YES]; }
- (void)rightMouseUp:(NSEvent *)event { [self.mode button:@"right" event:event down:NO]; }
- (void)otherMouseDown:(NSEvent *)event { [self.mode button:@"middle" event:event down:YES]; }
- (void)otherMouseUp:(NSEvent *)event { [self.mode button:@"middle" event:event down:NO]; }
- (void)scrollWheel:(NSEvent *)event { [self.mode wheel:event]; }
@end

@implementation VIMFWProgramWindow
- (VIMFWProgramView *)view { return (VIMFWProgramView *)self.contentView; }
// Menues und Hinweise nehmen dem Programm nicht die Tastatur weg.
- (BOOL)canBecomeKeyWindow { return self.entry[@"main"] || self.entry[@"dialog"]; }
- (BOOL)canBecomeMainWindow { return self.entry[@"main"] != nil; }
// Windows legt den Platz fest, auch halb ausserhalb des Schirms.
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen { return frame; }
@end

#pragma mark - Steuerung
@implementation VIMFWProgramMode {
    NSString *_directory, *_agent; NSFileHandle *_log; VIMFWProgramLink *_link; VIMQMPConnection *_control, *_installer; NSTimer *_beat; NSStatusItem *_status; NSRect _area; NSSize _guest;
    NSMutableDictionary<NSNumber *, VIMFWProgramWindow *> *_windows; NSArray<NSNumber *> *_order; NSNumber *_front, *_wantedFront; NSDate *_wantedUntil, *_waiting, *_heard; NSMutableDictionary<NSString *, NSImage *> *_icons;
    NSMutableArray<NSString *> *_queued; NSMutableSet<NSString *> *_retried; NSDictionary *_latest; NSArray *_observers; BOOL _listed;
    // Abgekoppelt: Nummern der Fenster, ihr Platz im Streifen, wann er zuletzt geschickt wurde, die vereinbarte Aufloesung mit Folgenummer.
    NSMutableArray<NSNumber *> *_detached; NSMutableDictionary<NSNumber *, NSValue *> *_slots; NSMutableDictionary<NSNumber *, NSDate *> *_asked, *_missing; NSMutableSet<NSNumber *> *_shown; NSCountedSet<NSNumber *> *_moves; NSInteger _rows, _seq, _accepted; NSSize _splitSize; NSDate *_splitUntil; NSArray *_open; NSMenu *_detachMenu; NSEvent *_press;
}
- (instancetype)initWithMachine:(VIMMachine *)machine view:(VIMMetalView *)view directory:(NSString *)directory agent:(NSString *)agent log:(NSFileHandle *)log {
    if ((self = [super init])) {
        _machine = machine; _view = view; _directory = [directory copy]; _agent = [agent copy]; _log = log;
        _windows = [NSMutableDictionary dictionary]; _icons = [NSMutableDictionary dictionary]; _queued = [NSMutableArray array]; _retried = [NSMutableSet set]; _programs = @[]; _detached = [NSMutableArray array]; _slots = [NSMutableDictionary dictionary]; _asked = [NSMutableDictionary dictionary]; _missing = [NSMutableDictionary dictionary]; _shown = [NSMutableSet set]; _moves = [NSCountedSet set];
        __weak typeof(self) weak = self; NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        _observers = @[[center addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [weak placeScreen]; }]];
    }
    return self;
}
- (NSString *)socket { return [_directory stringByAppendingPathComponent:@"fenster"]; }
- (BOOL)portConfigured { return self.machine.configuration[VIMFWProgramWindowsKey] != nil; }
- (NSArray<NSString *> *)arguments {
    if (!self.portConfigured) return @[];
    return @[@"-chardev", [NSString stringWithFormat:@"socket,id=fwfenster,path=%@,server=on,wait=off", [self.socket stringByReplacingOccurrencesOfString:@"," withString:@",,"]],
             @"-device", [@"virtserialport,bus=guestserial.0,chardev=fwfenster,id=fwfensterport,name=" stringByAppendingString:VIMFWProgramsPort]];
}
- (void)startWithControl:(VIMQMPConnection *)control {
    _control = control; self.started = YES;
    if (self.portConfigured) [self openLink];
    if ([self.machine.editableConfiguration[VIMFWProgramWindowsKey] boolValue]) [self show];
}
- (void)openLink {
    if (_link) return;
    _link = [[VIMFWProgramLink alloc] initWithPath:self.socket]; __weak typeof(self) weak = self;
    _link.received = ^(NSDictionary *message) { [weak receive:message]; }; [_link open];
    _beat = [NSTimer timerWithTimeInterval:4 repeats:YES block:^(NSTimer *timer) { [weak beat]; }]; [NSRunLoop.mainRunLoop addTimer:_beat forMode:NSRunLoopCommonModes];
}
/// Steckt den Anschluss in die laufende VM, damit das erste Einschalten keinen Neustart braucht.
- (void)plugPort:(void (^)(NSError *error))done {
    if (_link) { done(nil); return; }
    NSDictionary *address = @{@"type": @"unix", @"data": @{@"path": self.socket}};
    [_control execute:@"chardev-add" arguments:@{@"id": @"fwfenster", @"backend": @{@"type": @"socket", @"data": @{@"addr": address, @"server": @YES, @"wait": @NO}}} completion:^(id result, NSError *error) {
        if (error) { done(error); return; }
        [self->_control execute:@"device_add" arguments:@{@"driver": @"virtserialport", @"bus": @"guestserial.0", @"chardev": @"fwfenster", @"id": @"fwfensterport", @"name": VIMFWProgramsPort} completion:^(id added, NSError *failure) {
            if (!failure) [self openLink];
            else [self->_control execute:@"chardev-remove" arguments:@{@"id": @"fwfenster"} completion:^(id removed, NSError *ignored) {}];
            done(failure);
        }];
    }];
}
- (void)note:(NSString *)text { [_log writeData:[[NSString stringWithFormat:@"[Fensterwerk] Programmfenster: %@\n", text] dataUsingEncoding:NSUTF8StringEncoding]]; }
- (NSWindow *)desktop { return self.controller.window; }
/// Die App braucht den Helfer in Windows gerade.
- (BOOL)engaged { return self.active || self.split || self.preparing; }
- (void)abandon { self.preparing = NO; [self endSplit]; [self showDesktop]; }

#pragma mark Ein und aus
- (void)show {
    if (self.active || !self.started) return;
    [self endSplit]; self.preparing = NO;
    if (self.desktop.styleMask & NSWindowStyleMaskFullScreen) {
        [self.desktop toggleFullScreen:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (!(self.desktop.styleMask & NSWindowStyleMaskFullScreen)) [self show]; }); return;
    }
    self.active = YES; self.secure = NO; _latest = nil; _waiting = NSDate.date;
    [self plugPort:^(NSError *error) {
        if (!self.active) return;
        if (error) { [self showDesktop]; VIMPresentError(error, self.desktop); return; }
        [self->_link send:@{@"t": @"hello"}]; if (self.ready) [self begin];
    }];
}
/// Windows antwortet. Der Desktop bleibt sichtbar, bis die erste Fensterliste da ist.
- (void)begin {
    [self placeScreen]; [_link send:@{@"t": @"mode", @"on": @YES, @"fresh": @YES}]; [_link send:@{@"t": @"programs"}];
    if (_status) return;
    _status = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *image = [NSImage imageWithSystemSymbolName:@"macwindow.on.rectangle" accessibilityDescription:nil]; image.template = YES;
    _status.button.image = image; _status.button.toolTip = self.machine.name; [_status.button setAccessibilityLabel:self.machine.name];
    _status.menu = [NSMenu new]; _status.menu.delegate = self;
}
- (void)showDesktop {
    if (!self.active) return;
    self.active = NO; [_link send:@{@"t": @"mode", @"on": @NO}];
    if (_status) { [NSStatusBar.systemStatusBar removeStatusItem:_status]; _status = nil; }
    [self hidePrograms]; _area = NSZeroRect;
    [self.desktop makeKeyAndOrderFront:nil]; [self.view updateWindowVisibility];
    if (self.screenChanged) self.screenChanged();
}
- (void)hidePrograms {
    self.view.programFrameHandler = nil; self.view.programsBesideView = NO; self.view.programCursorChanged = nil; self.view.programKeyFilter = nil;
    if (self.view.inputProxy) { [self.view releaseInputCapture]; self.view.inputProxy = nil; }
    for (VIMFWProgramWindow *w in _windows.allValues) { w.delegate = nil; [w orderOut:nil]; [w close]; }
    [_windows removeAllObjects]; _order = nil; _front = nil; _wantedFront = nil;
}
- (void)stop {
    if (self.split) { self.split = NO; [_detached removeAllObjects]; [self hidePrograms]; self.view.hiddenRows = nil; }
    if (self.active) { self.active = NO; if (_status) [NSStatusBar.systemStatusBar removeStatusItem:_status]; _status = nil; [self hidePrograms]; [self.desktop makeKeyAndOrderFront:nil]; }
    [_beat invalidate]; _beat = nil; [_link close]; _link = nil; [_installer close]; _installer = nil; self.started = self.ready = NO;
    for (id observer in _observers) [NSNotificationCenter.defaultCenter removeObserver:observer]; _observers = nil;
}
- (void)beat {
    if (self.split) { [self beatSplit]; return; }
    if (!self.active && !self.preparing) return;
    if (self.preparing && self.ready) return;
    if (self.ready && ((VIMSession *)self.controller).paused) { _heard = NSDate.date; return; }
    if (self.ready && -_heard.timeIntervalSinceNow < 13) { [_link send:@{@"t": @"mode", @"on": @YES}]; return; }
    if (self.ready) {
        // Abgemeldet oder neu gestartet: Der Desktop zeigt, was Windows gerade tut.
        self.ready = NO; _latest = nil; _waiting = NSDate.date; [self note:@"Windows antwortet nicht mehr"];
        [self hidePrograms]; [self.desktop makeKeyAndOrderFront:nil]; [self.view updateWindowVisibility]; if (self.screenChanged) self.screenChanged();
    }
    [_link send:@{@"t": @"hello"}];
    // Der Helfer meldet sich beim Anmelden. Fehlt er danach, bietet die App die Einrichtung an.
    if (!self.installing && -_waiting.timeIntervalSinceNow > 7) [self checkAgent];
}

#pragma mark Bild und Platz
- (NSSize)screenSize { return self.active && self.ready && !self.secure ? _area.size : NSZeroSize; }
- (void)placeScreen {
    if (!self.active) return;
    NSRect area = (self.desktop.screen ?: NSScreen.mainScreen).visibleFrame;
    if (!NSEqualRects(area, _area)) { _area = area; if (_latest) [self layout:_latest]; }
    if (self.screenChanged) self.screenChanged();
}
- (void)picture:(IOSurfaceRef)surface {
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (VIMFWProgramWindow *w in _windows.allValues) if (!w.miniaturized && !w.minimizing) w.view.picture.contents = (__bridge id)surface;
    [CATransaction commit];
}
/// Wo der ganze Windows-Schirm fuer dieses Fenster liegt. Jedes abgekoppelte Fenster hat seinen eigenen Platz, Menues und Dialoge folgen ihrem Fenster.
- (NSRect)areaOf:(VIMFWProgramWindow *)w {
    if (!self.split) return _area;
    VIMFWProgramWindow *base = _windows[w.entry[@"out"] ?: @0] ?: w;
    return VIMFWSplitArea(base.frame, VIMFWProgramsRect(base.entry), _guest, 1 / MAX(.5, ((VIMSession *)self.controller).windowsEffectiveBackingScale));
}
/// Das ganze VM-Bild liegt hinter jedem Fenster, verschoben um dessen Platz. Das Fenster schneidet es zu.
- (void)placePicture:(VIMFWProgramWindow *)w {
    CGFloat s = VIMFWProgramsScale(_guest, [self areaOf:w]); NSRect r = VIMFWProgramsRect(w.entry);
    w.view.picture.frame = NSMakeRect(-r.origin.x * s, NSHeight(w.view.bounds) + r.origin.y * s - _guest.height * s, _guest.width * s, _guest.height * s);
    w.view.picture.magnificationFilter = w.view.picture.minificationFilter = self.view.nearestNeighborScaling ? kCAFilterNearest : kCAFilterLinear;
    w.view.layer.cornerRadius = [w.entry[@"round"] doubleValue] * s;
}

#pragma mark Nachrichten aus Windows
- (void)receive:(NSDictionary *)m {
    NSString *kind = m[@"t"]; _heard = NSDate.date;
    if ([kind isEqual:@"hello"]) {
        BOOL first = !self.ready; NSInteger version = [m[@"v"] integerValue];
        if (version != VIMFWProgramsVersion) { if (self.engaged && !self.installing) [self install]; return; }
        self.ready = YES; self.installing = NO;
        if (self.split) { [self sendSplit:YES]; return; }
        if (self.preparing) { [self prepared]; return; }
        if (first && _detachMenu) { [_link send:@{@"t": @"open"}]; [self fillDetachMenu:_detachMenu]; }
        // Nach einer neuen Anmeldung in Windows beginnt der Helfer von vorn.
        if (self.active) { if (first) [self note:@"Windows ist bereit"]; [self begin]; }
        return;
    }
    if ([kind isEqual:@"unknown"]) {
        // Der Helfer kennt die Liste nach einem Neustart noch nicht.
        // Ein zweites Mal heisst: Das Programm steht nicht mehr im Startmenue.
        NSString *identifier = m[@"id"];
        if ([_retried containsObject:identifier]) {
            [_retried removeObject:identifier];
            NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.programs.not-found", @"This program is no longer in the Windows Start menu."); a.informativeText = VIMFWText(identifier, 200) ?: @""; VIMPresentAlert(a, nil, nil); return;
        }
        [_retried addObject:identifier];
        if (_queued.count < 10) [_queued addObject:identifier];
        [_link send:@{@"t": @"programs"}];
        return;
    }
    if ([kind isEqual:@"alive"]) return;
    if ([kind isEqual:@"open"]) { if ([m[@"list"] isEqual:_open]) return; _open = m[@"list"]; if (_detachMenu) [self fillDetachMenu:_detachMenu]; return; }
    if ([kind isEqual:@"left"] && self.split) { [self note:@"Windows hat die Fenster angedockt"]; [self endSplit]; return; }
    if ([kind isEqual:@"left"] || [kind isEqual:@"problem"]) { if (m[@"n"]) [self note:VIMFWText(m[@"n"], 300) ?: @""]; return; }
    if ([kind isEqual:@"icon"]) {
        NSData *data = [[NSData alloc] initWithBase64EncodedString:m[@"png"] options:0]; NSBitmapImageRep *rep = data.length < 1 << 18 ? [NSBitmapImageRep imageRepWithData:data] : nil;
        if (rep && rep.pixelsWide <= 256 && rep.pixelsHigh <= 256) { NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)]; [image addRepresentation:rep]; _icons[m[@"id"]] = image; }
        return;
    }
    if ([kind isEqual:@"programs"]) {
        self.programs = m[@"list"]; _listed = YES; NSArray *queued = _queued.copy; [_queued removeAllObjects];
        for (NSString *identifier in queued) [_link send:@{@"t": @"run", @"id": identifier}];
        return;
    }
    if ([kind isEqual:@"windows"] && self.active) [self layout:m];
    else if ([kind isEqual:@"windows"] && self.split) [self layoutSplit:m];
}
- (void)layout:(NSDictionary *)m {
    _latest = m; _guest = NSMakeSize([m[@"w"] doubleValue], [m[@"h"] doubleValue]);
    BOOL secure = m[@"secure"] != nil;
    if (secure != self.secure) {
        // Anmeldung, Sperre und Sicherheitsabfrage zeichnet Windows auf einem eigenen Desktop. Dafuer kommt der ganze Bildschirm zurueck.
        self.secure = secure;
        if (secure) { [self hidePrograms]; [self.desktop makeKeyAndOrderFront:nil]; [self.view updateWindowVisibility]; }
        if (self.screenChanged) self.screenChanged();
    }
    if (secure) return;
    if (!self.view.programFrameHandler) {
        __weak typeof(self) weak = self;
        self.view.programFrameHandler = ^(IOSurfaceRef surface) { [weak picture:surface]; };
        self.view.programCursorChanged = ^{ VIMFWProgramMode *mode = weak; NSPoint p = NSEvent.mouseLocation; for (VIMFWProgramWindow *w in mode->_windows.allValues) if (w.visible && NSPointInRect(p, w.frame)) { [mode.cursor set]; break; } };
        self.view.programKeyFilter = ^BOOL(NSEvent *event) { return [weak shortcut:event]; };
        [self.desktop orderOut:nil]; [self.view updateWindowVisibility];
    }
    self.view.programPixelsPerPoint = 1 / MAX(.1, VIMFWProgramsScale(_guest, _area));
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    NSMutableSet *gone = [NSMutableSet setWithArray:_windows.allKeys]; NSMutableArray *order = [NSMutableArray array];
    for (NSDictionary *entry in m[@"list"]) {
        NSNumber *identifier = entry[@"id"]; VIMFWProgramWindow *w = _windows[identifier]; [gone removeObject:identifier];
        BOOL small = entry[@"min"] != nil;
        if (!w) { if (small) continue; w = [self addWindow:entry]; }
        if (small) {
            if (!w.miniaturized && !w.minimizing && !(w.restoring && -w.restoring.timeIntervalSinceNow < 2)) [self minimize:w];
            continue;
        }
        w.restoring = nil; w.entry = entry; if (![w.title isEqual:entry[@"n"]]) w.title = entry[@"n"];
        if (w.miniaturized) { w.minimizing = NO; [w deminiaturize:nil]; }
        [order addObject:identifier];
        NSWindowStyleMask mask = NSWindowStyleMaskBorderless | (entry[@"main"] ? NSWindowStyleMaskMiniaturizable : 0) | (entry[@"size"] && !entry[@"max"] ? NSWindowStyleMaskResizable : 0);
        if (w.styleMask != mask && !w.inLiveResize) w.styleMask = mask;
        NSWindowLevel level = entry[@"top"] && entry[@"main"] ? NSFloatingWindowLevel : NSNormalWindowLevel; if (w.level != level) w.level = level;
        NSRect frame = VIMFWProgramsFrame(VIMFWProgramsRect(entry), _guest, _area);
        // Der Mac rundet auf ganze Bildpunkte. Kleinste Abweichungen setzen das Fenster nicht neu.
        if (!w.inLiveResize && !VIMFWProgramsSameRect(w.frame, frame, .6)) { w.placing = YES; [w setFrame:frame display:NO]; w.placing = NO; }
        [self placePicture:w];
    }
    for (NSNumber *identifier in gone) { VIMFWProgramWindow *w = _windows[identifier]; w.delegate = nil; [w orderOut:nil]; [w close]; [_windows removeObjectForKey:identifier]; }
    [CATransaction commit];
    [self stack:order]; [self focus:m[@"front"]];
}

#pragma mark Abgekoppelte Fenster
- (NSString *)detachProblem {
    VIMSession *session = (VIMSession *)self.controller;
    if (!session.dynamicResolutionEnabled) return VIMLocalized(@"fw.detach.fixed-resolution", @"Windows needs a taller screen for this. Turn on “Auto-Fit Window Resolution” under “View” > “Resolution”.");
    if (!VIMFWSplitRows([session windowsDesktopPixelSize].height)) return VIMLocalized(@"fw.detach.no-room", @"There is not enough room above the Windows desktop. Make the VM window lower and try again.");
    return nil;
}
- (void)tell:(NSString *)title detail:(NSString *)detail { NSAlert *a = [NSAlert new]; a.messageText = title; a.informativeText = detail ?: @""; VIMPresentAlert(a, self.desktop, nil); }
- (void)refuse:(NSString *)reason { [self note:reason]; [self tell:VIMLocalized(@"fw.detach.failed", @"The window could not be detached") detail:reason]; }
- (void)detach:(NSNumber *)identifier {
    if (self.active || !self.ready || [_detached containsObject:identifier]) return;
    NSString *problem = [self detachProblem]; if (problem) { [self refuse:problem]; return; }
    [_detached addObject:identifier]; [_missing removeObjectForKey:identifier]; [_shown removeObject:identifier]; _heard = NSDate.date;
    [self note:[@"Abkoppeln: " stringByAppendingString:[self programOf:identifier]]];
    if (self.split) { [self sendSplit:NO]; return; }
    self.split = YES; self.secure = NO; _rows = 0; _latest = nil; _accepted = -1; _splitUntil = [NSDate dateWithTimeIntervalSinceNow:12];
    // Die Sitzung fragt beim Setzen der Aufloesung nach den verborgenen Zeilen, damit gilt der Streifen.
    if (self.screenChanged) self.screenChanged();
}
- (NSString *)programOf:(NSNumber *)identifier { for (NSDictionary *entry in _open) if ([entry[@"id"] isEqual:identifier]) return VIMFWText(entry[@"p"], 100) ?: @"?"; return @"?"; }
- (void)attach:(NSNumber *)identifier {
    [self note:[@"Andocken: " stringByAppendingString:[self programOf:identifier]]];
    [_detached removeObject:identifier]; [_slots removeObjectForKey:identifier]; [_asked removeObjectForKey:identifier]; while ([_moves containsObject:identifier]) [_moves removeObject:identifier];
    if (_detached.count) [self sendSplit:NO]; else [self endSplit];
}
- (void)endSplit {
    if (!self.split) return;
    self.split = NO; self.secure = NO; [_detached removeAllObjects]; [_slots removeAllObjects]; [_asked removeAllObjects]; [_missing removeAllObjects]; [_shown removeAllObjects]; [_moves removeAllObjects]; _latest = nil; _press = nil;
    // Erst holt Windows die Fenster zurueck, dann wird der Schirm wieder kleiner. Bis dahin bleibt der Streifen verborgen.
    [_link send:@{@"t": @"mode", @"on": @NO}]; [self hidePrograms]; [self.view updateWindowVisibility]; if (self.screenChanged) self.screenChanged();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!self.split) self.view.hiddenRows = nil; });
}
- (NSInteger)hiddenRowsForDesktop:(NSSize)pixels {
    if (!self.split) return 0;
    NSInteger rows = VIMFWSplitRows(pixels.height);
    if (!rows) { dispatch_async(dispatch_get_main_queue(), ^{ if (self.split) { [self endSplit]; [self refuse:[self detachProblem] ?: @""]; } }); return 0; }
    if (rows != _rows || !NSEqualSizes(pixels, _splitSize)) {
        _rows = rows; _splitSize = pixels; [_slots removeAllObjects]; [_asked removeAllObjects];
        // Bilder in der bisherigen Aufloesung treffen noch ein, auch bei ihnen bleibt der Streifen verborgen.
        NSMutableDictionary *hidden = [self.view.hiddenRows mutableCopy] ?: [NSMutableDictionary dictionary]; hidden[@((NSInteger)pixels.height + rows)] = @(rows); [hidden removeObjectForKey:@((NSInteger)pixels.height)]; self.view.hiddenRows = hidden;
        [self sendSplit:YES];
    }
    return rows;
}
- (void)sendSplit:(BOOL)fresh {
    if (!_rows) return;
    _seq++; _splitUntil = [NSDate dateWithTimeIntervalSinceNow:12]; [self keepSplit:fresh];
}
- (void)keepSplit:(BOOL)fresh {
    NSMutableDictionary *m = [@{@"t": @"mode", @"on": @YES, @"top": @(_rows), @"h": @((NSInteger)_splitSize.height + _rows), @"seq": @(_seq), @"out": _detached.copy} mutableCopy]; if (fresh) m[@"fresh"] = @YES;
    [_link send:m];
}
- (void)beatSplit {
    if (((VIMSession *)self.controller).paused) { _heard = NSDate.date; _splitUntil = [NSDate dateWithTimeIntervalSinceNow:12]; return; }
    if (-_heard.timeIntervalSinceNow > 13) { self.ready = NO; [self note:@"Windows antwortet nicht mehr"]; [self endSplit]; return; }
    if (_accepted != _seq && _splitUntil.timeIntervalSinceNow < 0) { [self endSplit]; [self refuse:VIMLocalized(@"fw.detach.resolution-refused", @"Windows did not switch to the taller screen. Check that VMware Tools is installed in Windows.")]; return; }
    if (_rows) [self keepSplit:NO];
}
/// Bringt ein abgekoppeltes Fenster in Windows an seinen Platz im Streifen. YES, sobald es dort liegt.
- (BOOL)settle:(NSDictionary *)entry moving:(NSNumber *)moving {
    NSNumber *identifier = entry[@"id"]; NSRect now = VIMFWProgramsRect(entry); NSSize strip = NSMakeSize(_guest.width, _rows);
    if (!_slots[identifier]) {
        NSRect slot = VIMFWSplitSlot([self othersThan:identifier], entry[@"max"] ? NSMakeSize(_guest.width * .6, strip.height) : now.size, strip);
        if (NSIsEmptyRect(slot)) { [self giveUp:identifier reason:VIMLocalized(@"fw.detach.full", @"There is no room for another detached window. Attach one of the others or make the VM window wider.")]; return NO; }
        _slots[identifier] = [NSValue valueWithRect:slot]; [self move:identifier to:slot]; return NO;
    }
    NSRect slot = _slots[identifier].rectValue; BOOL there = fabs(now.origin.x - slot.origin.x) < 3 && fabs(now.origin.y - slot.origin.y) < 3 && !entry[@"max"];
    if (there) { [_asked removeObjectForKey:identifier]; while ([_moves containsObject:identifier]) [_moves removeObject:identifier]; slot.size = now.size; _slots[identifier] = [NSValue valueWithRect:slot]; return YES; }
    if ([moving isEqual:identifier]) return NO;
    // Manche Programme bestimmen ihren Platz selbst. Im Streifen ist er recht, sonst bleibt das Fenster auf dem Desktop.
    if ([_moves countForObject:identifier] > 6) {
        if (!entry[@"max"] && NSMinY(now) >= 0 && NSMaxY(now) <= _rows) { _slots[identifier] = [NSValue valueWithRect:now]; return YES; }
        [self giveUp:identifier reason:VIMLocalized(@"fw.detach.stubborn", @"The program does not let its window be moved.")]; return NO;
    }
    if (entry[@"max"]) slot.size = VIMFWSplitRoom(slot.origin, [self othersThan:identifier], strip); else if (_windows[identifier]) slot.size = now.size;
    if (!_asked[identifier] || -_asked[identifier].timeIntervalSinceNow > .8) [self move:identifier to:slot];
    return NO;
}
- (void)giveUp:(NSNumber *)identifier reason:(NSString *)reason {
    dispatch_async(dispatch_get_main_queue(), ^{ if ([self->_detached containsObject:identifier]) { [self attach:identifier]; [self refuse:reason]; } });
}
- (NSArray<NSValue *> *)othersThan:(NSNumber *)identifier { NSMutableDictionary *others = _slots.mutableCopy; [others removeObjectForKey:identifier]; return others.allValues; }
- (void)move:(NSNumber *)identifier to:(NSRect)r {
    _asked[identifier] = NSDate.date; [_moves addObject:identifier];
    [_link send:@{@"t": @"move", @"id": identifier, @"x": @((long)r.origin.x), @"y": @((long)r.origin.y), @"w": @((long)r.size.width), @"h": @((long)r.size.height)}];
    // Windows meldet nur Aenderungen. Bleibt das Fenster stehen, sieht die App selbst noch einmal nach.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (self.split && self->_latest && self->_asked[identifier]) [self layoutSplit:self->_latest]; });
}
/// Rechts neben dem VM-Fenster, sonst versetzt darueber, ganz auf dem Schirm.
- (NSRect)firstFrame:(NSSize)size {
    NSRect vm = self.desktop.frame, screen = (self.desktop.screen ?: NSScreen.mainScreen).visibleFrame; CGFloat step = 28 * _windows.count;
    CGFloat x = NSMaxX(vm) + 12 + size.width <= NSMaxX(screen) ? NSMaxX(vm) + 12 : NSMaxX(screen) - size.width - 24;
    return NSMakeRect(MAX(NSMinX(screen), x - step), MAX(NSMinY(screen), MIN(NSMaxY(vm), NSMaxY(screen)) - size.height - step), size.width, size.height);
}
- (void)layoutSplit:(NSDictionary *)m {
    // Listen von vor der letzten Vereinbarung zaehlen nicht, auch nicht fuer "Fenster ist weg".
    if (![m[@"seq"] isEqual:@(_seq)]) return;
    _latest = m; _accepted = _seq; _guest = NSMakeSize([m[@"w"] doubleValue], [m[@"h"] doubleValue]);
    BOOL secure = m[@"secure"] != nil;
    if (secure != self.secure) {
        // Anmeldung, Sperre und Sicherheitsabfrage nutzen den ganzen Schirm. So lange zeigt ihn das VM-Fenster vollstaendig.
        self.secure = secure; self.view.hiddenRows = secure ? nil : @{@((NSInteger)_splitSize.height + _rows): @(_rows)}; _order = nil;
        if (secure) { for (VIMFWProgramWindow *w in _windows.allValues) [w orderOut:nil]; [self.desktop makeKeyAndOrderFront:nil]; }
    }
    if (secure) return;
    if (!self.view.programFrameHandler) {
        __weak typeof(self) weak = self; self.view.programsBesideView = YES;
        self.view.programFrameHandler = ^(IOSurfaceRef surface) { [weak picture:surface]; };
        self.view.programCursorChanged = ^{ VIMFWProgramMode *mode = weak; NSInteger number = [NSWindow windowNumberAtPoint:NSEvent.mouseLocation belowWindowWithWindowNumber:0]; for (VIMFWProgramWindow *w in mode->_windows.allValues) if (w.windowNumber == number) { [mode.cursor set]; break; } };
        self.view.programKeyFilter = ^BOOL(NSEvent *event) { return [weak shortcut:event]; };
        [self.view updateWindowVisibility];
    }
    CGFloat scale = 1 / MAX(.5, ((VIMSession *)self.controller).windowsEffectiveBackingScale);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    NSMutableSet *gone = [NSMutableSet setWithArray:_windows.allKeys]; NSMutableArray *order = [NSMutableArray array]; NSMutableSet *listed = [NSMutableSet set];
    // Zuerst die abgekoppelten Fenster, danach richten sich ihre Menues und Dialoge.
    for (int pass = 0; pass < 2; pass++) for (NSDictionary *entry in m[@"list"]) {
        NSNumber *identifier = entry[@"id"], *parent = entry[@"out"]; BOOL own = [identifier isEqual:parent];
        if (own != (pass == 0) || ![_detached containsObject:parent ?: @0]) continue;
        [listed addObject:identifier]; VIMFWProgramWindow *w = _windows[identifier]; NSRect r = VIMFWProgramsRect(entry);
        if (entry[@"min"]) {
            [gone removeObject:identifier];
            if (!w) { if (!_asked[identifier]) { _asked[identifier] = NSDate.date; [_link send:@{@"t": @"restore", @"id": identifier}]; } }
            else if (!w.miniaturized && !w.minimizing && !(w.restoring && -w.restoring.timeIntervalSinceNow < 2)) [self minimize:w];
            continue;
        }
        NSSize size = NSMakeSize(r.size.width * scale, r.size.height * scale);
        if (own) {
            BOOL settled = [self settle:entry moving:m[@"moving"]];
            if (!w && !settled) continue;
            if (!w) w = [self addWindow:entry frame:[self firstFrame:size]];
            NSRect before = VIMFWProgramsRect(w.entry);
            // Am Titel gezogen: Windows laesst los, und der Mac zieht sein Fenster weiter. So endet der Weg nicht am Rand des Streifens.
            if ([m[@"moving"] isEqual:identifier] && _press.window == w && (NSEvent.pressedMouseButtons & 1) && NSEqualSizes(before.size, r.size) && !NSEqualPoints(before.origin, r.origin)) [self carry:w];
        } else {
            VIMFWProgramWindow *base = _windows[parent]; if (!base || base.miniaturized || base.minimizing) continue;
            NSRect frame = VIMFWProgramsFrame(r, _guest, [self areaOf:base]);
            if (!w) w = [self addWindow:entry frame:frame];
            else if (!VIMFWProgramsSameRect(w.frame, frame, .6)) { w.placing = YES; [w setFrame:frame display:NO]; w.placing = NO; }
        }
        [gone removeObject:identifier]; w.restoring = nil; w.entry = entry; if (![w.title isEqual:entry[@"n"]]) w.title = entry[@"n"];
        if (w.miniaturized) { w.minimizing = NO; [w deminiaturize:nil]; }
        if (own) {
            NSWindowStyleMask mask = NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable | (entry[@"size"] ? NSWindowStyleMaskResizable : 0); if (w.styleMask != mask && !w.inLiveResize) w.styleMask = mask;
            NSWindowLevel level = entry[@"top"] ? NSFloatingWindowLevel : NSNormalWindowLevel; if (w.level != level) w.level = level;
            NSSize room = VIMFWSplitRoom([_slots[identifier] rectValue].origin, [self othersThan:identifier], NSMakeSize(_guest.width, _rows)); w.maxSize = NSMakeSize(MAX(80, room.width * scale), MAX(40, room.height * scale));
            // Die linke obere Ecke bestimmt der Mac, die Groesse Windows.
            if (!w.inLiveResize && !(w.sized && -w.sized.timeIntervalSinceNow < .6) && !entry[@"max"] && (fabs(NSWidth(w.frame) - size.width) > .6 || fabs(NSHeight(w.frame) - size.height) > .6)) {
                w.placing = YES; [w setFrame:NSMakeRect(NSMinX(w.frame), NSMaxY(w.frame) - size.height, size.width, size.height) display:NO]; w.placing = NO;
            }
        }
        [self placePicture:w];
    }
    for (NSNumber *identifier in gone) { VIMFWProgramWindow *w = _windows[identifier]; w.delegate = nil; [w orderOut:nil]; [w close]; [_windows removeObjectForKey:identifier]; }
    for (NSDictionary *entry in m[@"list"]) if (_windows[entry[@"id"]] && !entry[@"min"]) [order addObject:entry[@"id"]];
    [CATransaction commit];
    // Manche Programme verstecken ihr Fenster kurz, wenn Windows den Schirm wechselt. Erst wenn es zwei Sekunden fehlt, gilt es als geschlossen.
    [_shown addObjectsFromArray:_windows.allKeys]; NSNumber *lost = nil;
    for (NSNumber *identifier in _detached.copy) {
        if ([listed containsObject:identifier]) { [_missing removeObjectForKey:identifier]; continue; }
        if (!_missing[identifier]) {
            _missing[identifier] = NSDate.date;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (self.split && self->_latest && self->_missing[identifier]) [self layoutSplit:self->_latest]; });
        }
        if (-_missing[identifier].timeIntervalSinceNow < 2) continue;
        [self note:[@"Fenster fehlt in Windows: " stringByAppendingString:[self programOf:identifier]]]; if (![_shown containsObject:identifier]) lost = identifier;
        [_detached removeObject:identifier]; [_slots removeObjectForKey:identifier]; [_asked removeObjectForKey:identifier]; [_missing removeObjectForKey:identifier];
    }
    if (!_detached.count) [self endSplit];
    if (lost) [self refuse:VIMLocalized(@"fw.detach.vanished", @"The program closed or hid its window when Windows switched to the taller screen.")];
    if (!self.split) return;
    [self stack:order]; [self focus:m[@"front"]];
}
- (void)carry:(VIMFWProgramWindow *)w {
    NSEvent *press = _press; _press = nil;
    if (self.view.inputHandler) self.view.inputHandler(@[@{@"type": @"btn", @"data": @{@"button": @"left", @"down": @NO}}]);
    // Erst nach dieser Meldung: Der Aufruf kehrt unter Umstaenden erst zurueck, wenn die Maustaste losgelassen ist.
    dispatch_async(dispatch_get_main_queue(), ^{ if (w.visible) [w performWindowDragWithEvent:press]; });
}
/// Der Helfer ist eingerichtet, jetzt laesst sich ein Fenster waehlen.
- (void)prepared {
    self.preparing = NO; [_link send:@{@"t": @"open"}];
    [self tell:VIMLocalized(@"fw.detach.ready", @"Windows is ready") detail:VIMLocalized(@"fw.detach.ready-detail", @"Choose the window under “View” > “Detach Window”.")];
}
- (void)prepare:(id)sender {
    if (self.engaged || !self.started) return;
    self.preparing = YES; _waiting = NSDate.date;
    [self plugPort:^(NSError *error) {
        if (error) { self.preparing = NO; VIMPresentError(error, self.desktop); return; }
        // Mit dem Eintrag startet die VM kuenftig gleich mit dem Anschluss.
        if (!self.portConfigured) [self.machine saveSettings:@{VIMFWProgramWindowsKey: @NO} error:nil];
        [self->_link send:@{@"t": @"hello"}];
        // Ein eingerichteter Helfer antwortet sofort. Sonst kommt die Frage gleich und nicht erst nach mehreren Sekunden.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (self.started && self.preparing && !self.ready && !self.installing) [self checkAgent]; });
    }];
}
- (NSMenu *)detachMenu {
    if (self.active || !self.started) return nil;
    NSMenu *menu = [NSMenu new]; menu.autoenablesItems = NO; menu.delegate = self; _detachMenu = menu;
    if (_link && !self.ready) [_link send:@{@"t": @"hello"}];
    if (self.ready) [_link send:@{@"t": @"open"}];
    [self fillDetachMenu:menu]; return menu;
}
- (void)fillDetachMenu:(NSMenu *)menu {
    [menu removeAllItems];
    if (!self.ready) {
        NSMenuItem *item = [menu addItemWithTitle:self.preparing ? VIMLocalized(@"fw.detach.preparing", @"Setting up Windows …") : VIMLocalized(@"fw.detach.prepare", @"Set Up Windows for This …") action:@selector(prepare:) keyEquivalent:@""]; item.target = self; item.enabled = !self.preparing; return;
    }
    for (NSDictionary *entry in _open) {
        NSMenuItem *item = [menu addItemWithTitle:entry[@"n"] action:@selector(toggleDetached:) keyEquivalent:@""]; item.target = self; item.representedObject = entry[@"id"];
        item.state = [_detached containsObject:entry[@"id"]] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (!_open.count) [menu addItemWithTitle:VIMLocalized(@"fw.programs.none-open", @"No program open") action:nil keyEquivalent:@""].enabled = NO;
    if (self.split) { [menu addItem:NSMenuItem.separatorItem]; [menu addItemWithTitle:VIMLocalized(@"fw.detach.attach-all", @"Attach All") action:@selector(attachAll:) keyEquivalent:@""].target = self; }
}
- (void)toggleDetached:(NSMenuItem *)sender { if ([_detached containsObject:sender.representedObject]) [self attach:sender.representedObject]; else [self detach:sender.representedObject]; }
- (void)attachAll:(id)sender { [self endSplit]; }
- (VIMFWProgramWindow *)addWindow:(NSDictionary *)entry { return [self addWindow:entry frame:VIMFWProgramsFrame(VIMFWProgramsRect(entry), _guest, _area)]; }
- (VIMFWProgramWindow *)addWindow:(NSDictionary *)entry frame:(NSRect)frame {
    VIMFWProgramWindow *w = [[VIMFWProgramWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO; w.identifier_ = entry[@"id"]; w.entry = entry; w.title = entry[@"n"]; w.opaque = NO; w.backgroundColor = NSColor.clearColor; w.hasShadow = YES;
    w.animationBehavior = NSWindowAnimationBehaviorNone; w.tabbingMode = NSWindowTabbingModeDisallowed; w.acceptsMouseMovedEvents = YES; w.minSize = NSMakeSize(80, 40); w.movable = NO;
    w.excludedFromWindowsMenu = !entry[@"main"]; w.collectionBehavior = entry[@"main"] ? NSWindowCollectionBehaviorManaged | NSWindowCollectionBehaviorParticipatesInCycle : NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle;
    // Auch neben einer VM im Vollbild sichtbar.
    if (self.split) { w.collectionBehavior |= NSWindowCollectionBehaviorFullScreenAuxiliary; w.movable = YES; }
    VIMFWProgramView *view = [[VIMFWProgramView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame))]; view.mode = self; w.contentView = view; w.initialFirstResponder = view;
    w.delegate = self; w.windowController = self.controller; _windows[entry[@"id"]] = w;
    IOSurfaceRef surface = self.view.programSurface; if (surface) view.picture.contents = (__bridge id)surface;
    return w;
}
/// Reihenfolge wie in Windows, von hinten nach vorn. Fenster anderer Mac-Programme bleiben dazwischen moeglich, bis sich in Windows etwas aendert.
- (void)stack:(NSArray<NSNumber *> *)order {
    if ([order isEqual:_order]) return;
    _order = order.copy; NSInteger below = 0;
    for (NSNumber *identifier in order.reverseObjectEnumerator) {
        VIMFWProgramWindow *w = _windows[identifier]; if (w.miniaturized) continue;
        if (NSApp.active || !below) [w orderFront:nil]; else [w orderWindow:NSWindowAbove relativeTo:below];
        below = w.windowNumber;
    }
}
/// Holt Windows ein Fenster nach vorn, bekommt es auf dem Mac die Tastatur. Eine eigene Wahl auf dem Mac gilt, bis Windows sie bestaetigt.
- (void)focus:(NSNumber *)front {
    if (_wantedFront && ![front isEqual:_wantedFront] && _wantedUntil.timeIntervalSinceNow > 0) return;
    _wantedFront = nil; if (!front || [front isEqual:_front]) return;
    _front = front; VIMFWProgramWindow *w = _windows[front];
    if (w && !w.keyWindow && w.canBecomeKeyWindow && NSApp.active && ([NSApp.keyWindow isKindOfClass:VIMFWProgramWindow.class] || !NSApp.keyWindow || (self.split && NSApp.keyWindow == self.desktop))) [w makeKeyWindow];
}

#pragma mark Mac-Fenster
- (void)command:(NSString *)command window:(VIMFWProgramWindow *)w { [_link send:@{@"t": command, @"id": w.identifier_}]; }
- (void)minimize:(VIMFWProgramWindow *)w {
    // Das Bild laeuft weiter, im Dock soll das Fenster stehen bleiben, wie es war.
    IOSurfaceRef surface = (__bridge IOSurfaceRef)w.view.picture.contents; NSRect r = NSIntersectionRect(VIMFWProgramsRect(w.entry), NSMakeRect(0, 0, _guest.width, _guest.height));
    w.minimizing = YES;
    if (surface && !NSIsEmptyRect(r) && NSMaxX(r) <= IOSurfaceGetWidth(surface) && NSMaxY(r) <= IOSurfaceGetHeight(surface) && IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL) == kIOReturnSuccess) {
        size_t stride = IOSurfaceGetBytesPerRow(surface); CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate((uint8_t *)IOSurfaceGetBaseAddress(surface) + (size_t)r.origin.y * stride + (size_t)r.origin.x * 4, r.size.width, r.size.height, 8, stride, color, kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaNoneSkipFirst);
        CGImageRef image = context ? CGBitmapContextCreateImage(context) : NULL;
        if (image) { w.miniwindowImage = [[NSImage alloc] initWithCGImage:image size:w.frame.size]; CGImageRelease(image); }
        if (context) CGContextRelease(context);
        CGColorSpaceRelease(color); IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
    }
    [w miniaturize:nil];
}
- (void)windowDidDeminiaturize:(NSNotification *)note {
    VIMFWProgramWindow *w = note.object; if (!w.minimizing) return;
    w.minimizing = NO; w.restoring = NSDate.date; [self command:@"restore" window:w];
}
- (void)windowDidBecomeKey:(NSNotification *)note {
    VIMFWProgramWindow *w = note.object; self.view.inputProxy = w.view; [w makeFirstResponder:w.view]; [self.view captureInput]; [(id<NSWindowDelegate>)self.controller windowDidBecomeKey:note];
    if ([w.identifier_ isEqual:_front]) return;
    _wantedFront = _front = w.identifier_; _wantedUntil = [NSDate dateWithTimeIntervalSinceNow:1]; [self command:@"front" window:w];
}
- (void)windowDidResignKey:(NSNotification *)note {
    if (self.view.inputProxy == ((VIMFWProgramWindow *)note.object).view) { [self.view releaseInputCapture]; self.view.inputProxy = nil; }
    [(id<NSWindowDelegate>)self.controller windowDidResignKey:note];
}
/// Windows bekommt den Platz, den der Nutzer auf dem Mac waehlt. Eigene Bewegungen nach einer Meldung aus Windows zaehlen nicht.
- (void)send:(VIMFWProgramWindow *)w {
    if (w.placing || w.miniaturized || w.minimizing) return;
    if (self.split) {
        if (!_slots[w.identifier_]) return;
        NSRect slot = _slots[w.identifier_].rectValue; NSSize size = VIMFWProgramsPixels(w.frame, _guest, [self areaOf:w]).size;
        if (fabs(size.width - [w.entry[@"w"] doubleValue]) < 2 && fabs(size.height - [w.entry[@"h"] doubleValue]) < 2) return;
        slot.size = size; w.sized = NSDate.date; [self move:w.identifier_ to:slot]; return;
    }
    NSRect p = VIMFWProgramsPixels(w.frame, _guest, _area), old = VIMFWProgramsRect(w.entry);
    if (fabs(p.origin.x - old.origin.x) < 2 && fabs(p.origin.y - old.origin.y) < 2 && fabs(p.size.width - old.size.width) < 2 && fabs(p.size.height - old.size.height) < 2) return;
    [_link send:@{@"t": @"move", @"id": w.identifier_, @"x": @((long)p.origin.x), @"y": @((long)p.origin.y), @"w": @((long)p.size.width), @"h": @((long)p.size.height)}];
}
- (void)windowDidMove:(NSNotification *)note { if (![note.object inLiveResize]) [self send:note.object]; }
- (void)windowDidResize:(NSNotification *)note {
    VIMFWProgramWindow *w = note.object; [CATransaction begin]; [CATransaction setDisableActions:YES]; [self placePicture:w]; [CATransaction commit]; [self send:w];
}
- (void)windowDidEndLiveResize:(NSNotification *)note { [self send:note.object]; }
- (BOOL)windowShouldClose:(NSWindow *)sender { [self command:@"close" window:(VIMFWProgramWindow *)sender]; return NO; }

#pragma mark Eingaben
- (NSCursor *)cursor { return self.view.programCursor; }
- (void)pointer:(NSEvent *)event {
    if (!self.view.inputHandler || !_guest.width) return;
    // Der Ort aus dem Ereignis selbst: Beim Ziehen wandert das Fenster unter dem Zeiger mit.
    CGEventRef source = event.CGEvent; NSPoint p = NSEvent.mouseLocation;
    if (source) { CGPoint q = CGEventGetLocation(source); p = NSMakePoint(q.x, NSMaxY(NSScreen.screens.firstObject.frame) - q.y); }
    VIMFWProgramWindow *w = [event.window isKindOfClass:VIMFWProgramWindow.class] ? (VIMFWProgramWindow *)event.window : nil;
    if (self.split && !w) return;
    NSPoint t = VIMFWProgramsPointer(p, _guest, self.split ? [self areaOf:w] : _area); [self.view noteGuestInputPulse];
    // Ein Ziehen nach unten endet am Streifen, sonst kaeme es auf dem Desktop an.
    if (self.split) t.y = MIN(t.y, floor((MAX(_rows, NSMaxY(VIMFWProgramsRect(w.entry))) - 1) / _guest.height * 32767));
    self.view.inputHandler(@[@{@"type": @"abs", @"data": @{@"axis": @"x", @"value": @((int)t.x)}}, @{@"type": @"abs", @"data": @{@"axis": @"y", @"value": @((int)t.y)}}]);
}
- (void)button:(NSString *)button event:(NSEvent *)event down:(BOOL)down {
    if ([button isEqual:@"left"]) _press = down ? event : nil;
    [self pointer:event]; if (self.view.inputHandler) self.view.inputHandler(@[@{@"type": @"btn", @"data": @{@"button": button, @"down": @(down)}}]);
}
- (void)wheel:(NSEvent *)event { [self pointer:event]; [self.view scrollWheel:event]; }
- (BOOL)shortcut:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown || ![NSApp.keyWindow isKindOfClass:VIMFWProgramWindow.class]) return NO;
    NSEventModifierFlags flags = event.modifierFlags; VIMFWProgramWindow *w = (VIMFWProgramWindow *)NSApp.keyWindow;
    NSString *what = VIMFWProgramsShortcut(event.charactersIgnoringModifiers, (flags & NSEventModifierFlagCommand) != 0, (flags & (NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0);
    if (!what) return NO;
    // Die gehaltene Cmd-Taste waere in Windows sonst die Windows-Taste.
    [self.view releasePressedKeys];
    if ([what isEqual:@"hide"]) [NSApp hide:nil]; else if (!event.isARepeat) [self command:what window:w];
    return YES;
}

#pragma mark Programme
- (void)runProgram:(NSString *)identifier {
    if (!identifier.length) return;
    if (!self.active) [self show];
    [_retried removeObject:identifier];
    if (_listed) { [_link send:@{@"t": @"run", @"id": identifier}]; return; }
    if (_queued.count < 10) [_queued addObject:identifier];
}
- (void)openProgram:(NSMenuItem *)sender { [self runProgram:sender.representedObject]; [NSApp activateIgnoringOtherApps:YES]; }
- (void)saveProgram:(NSMenuItem *)sender {
    NSString *identifier = sender.representedObject, *name = [sender.title stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    NSSavePanel *panel = [NSSavePanel savePanel]; panel.nameFieldStringValue = [name stringByAppendingPathExtension:@"app"]; panel.prompt = VIMLocalized(@"common.save", @"Save");
    NSURL *folder = [[NSFileManager.defaultManager URLsForDirectory:NSApplicationDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Fensterwerk"];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil]; panel.directoryURL = folder;
    panel.message = [NSString stringWithFormat:VIMLocalized(@"fw.programs.save-message", @"Creates a small Mac app that opens %@ in “%@”. It can be kept in the Dock."), sender.title, self.machine.name];
    [NSApp activateIgnoringOtherApps:YES];
    if ([panel runModal] != NSModalResponseOK || !panel.URL) return;
    NSError *error = nil; NSURL *app = [panel.URL.pathExtension.lowercaseString isEqual:@"app"] ? panel.URL : [panel.URL URLByAppendingPathExtension:@"app"];
    if ([self writeApp:app name:sender.title program:identifier error:&error]) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[app]]; else VIMPresentError(error, nil);
}
- (BOOL)writeApp:(NSURL *)app name:(NSString *)name program:(NSString *)identifier error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    // Das Sicherungsfenster hat das Ersetzen bestaetigt. Ersetzt wird trotzdem nur ein eigenes Startprogramm.
    if ([fm fileExistsAtPath:app.path]) {
        if (![fm fileExistsAtPath:[app URLByAppendingPathComponent:[@"Contents/Resources/Start." stringByAppendingString:VIMFWProgramLaunchExtension]].path]) {
            if (error) *error = [NSError errorWithDomain:@"Fensterwerk" code:1 userInfo:@{NSLocalizedDescriptionKey: VIMLocalized(@"fw.programs.foreign-app", @"Another app already has this name. Choose a different one.")}]; return NO;
        }
        if (![fm removeItemAtURL:app error:error]) return NO;
    }
    NSURL *contents = [app URLByAppendingPathComponent:@"Contents"], *run = [contents URLByAppendingPathComponent:@"MacOS/start"];
    for (NSString *part in @[@"MacOS", @"Resources"]) if (![fm createDirectoryAtURL:[contents URLByAppendingPathComponent:part] withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSDictionary *info = @{@"CFBundleExecutable": @"start", @"CFBundleIdentifier": [@"dev.pjlabs.fensterwerk.programm." stringByAppendingString:NSUUID.UUID.UUIDString], @"CFBundleName": name, @"CFBundlePackageType": @"APPL", @"CFBundleShortVersionString": @"1", @"CFBundleVersion": @"1"};
    NSString *script = [NSString stringWithFormat:@"#!/bin/sh\nexec /usr/bin/open -b %@ \"$(dirname \"$0\")/../Resources/Start.%@\"\n", NSBundle.mainBundle.bundleIdentifier, VIMFWProgramLaunchExtension];
    NSData *start = [NSJSONSerialization dataWithJSONObject:@{@"Machine": self.machine.configuration[@"Identifier"] ?: @"", @"Program": identifier} options:0 error:error];
    if (!start || ![info writeToURL:[contents URLByAppendingPathComponent:@"Info.plist"] error:error] || ![start writeToURL:[contents URLByAppendingPathComponent:[@"Resources/Start." stringByAppendingString:VIMFWProgramLaunchExtension]] options:NSDataWritingAtomic error:error] ||
        ![script writeToURL:run atomically:YES encoding:NSUTF8StringEncoding error:error] || ![fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:run.path error:error]) return NO;
    NSImage *icon = _icons[identifier].copy; if (icon) { icon.size = NSMakeSize(128, 128); [NSWorkspace.sharedWorkspace setIcon:icon forFile:app.path options:0]; }
    return YES;
}
- (NSMenu *)programMenuForSaving:(BOOL)save {
    NSMenu *menu = [NSMenu new];
    for (NSDictionary *p in self.programs) {
        NSMenuItem *item = [menu addItemWithTitle:p[@"n"] action:save ? @selector(saveProgram:) : @selector(openProgram:) keyEquivalent:@""];
        item.target = self; item.representedObject = p[@"id"]; item.image = _icons[p[@"id"]];
    }
    if (!self.programs.count) [menu addItemWithTitle:VIMLocalized(@"fw.programs.loading", @"Programs appear once Windows is ready") action:nil keyEquivalent:@""].enabled = NO;
    return menu;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu == _detachMenu) { [self fillDetachMenu:menu]; return; }
    [menu removeAllItems]; [menu addItemWithTitle:self.machine.name action:nil keyEquivalent:@""].enabled = NO;
    NSArray *open = _latest[@"list"]; BOOL any = NO;
    for (NSDictionary *entry in open) if (entry[@"main"] && [entry[@"n"] length]) {
        NSMenuItem *item = [menu addItemWithTitle:entry[@"n"] action:@selector(showWindow:) keyEquivalent:@""]; item.target = self; item.representedObject = entry; item.indentationLevel = 1; any = YES;
        if ([entry[@"id"] isEqual:_front]) item.state = NSControlStateValueOn;
    }
    if (!any) { NSMenuItem *none = [menu addItemWithTitle:VIMLocalized(@"fw.programs.none-open", @"No program open") action:nil keyEquivalent:@""]; none.indentationLevel = 1; none.enabled = NO; }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:VIMLocalized(@"fw.programs.open", @"Open Program") action:nil keyEquivalent:@""].submenu = [self programMenuForSaving:NO];
    [menu addItemWithTitle:VIMLocalized(@"fw.programs.save", @"Save as Mac App") action:nil keyEquivalent:@""].submenu = [self programMenuForSaving:YES];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:VIMLocalized(@"fw.programs.desktop", @"Show Windows Desktop") action:@selector(leave:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:VIMLocalized(@"menu.vm-settings", @"VM Settings…") action:@selector(settings:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:VIMLocalized(@"menu.shut-down", @"Shut Down") action:@selector(shutDown:) keyEquivalent:@""].target = self;
}
- (void)showWindow:(NSMenuItem *)sender {
    NSDictionary *entry = sender.representedObject; VIMFWProgramWindow *w = _windows[entry[@"id"]]; [NSApp activateIgnoringOtherApps:YES];
    if (w.miniaturized) [w deminiaturize:nil]; else if (w) [w makeKeyAndOrderFront:nil]; else [_link send:@{@"t": @"restore", @"id": entry[@"id"]}];
}
- (void)leave:(id)sender { [NSApp activateIgnoringOtherApps:YES]; [NSApp sendAction:NSSelectorFromString(@"toggleProgramWindows:") to:self.controller from:sender]; }
- (void)settings:(id)sender { [NSApp activateIgnoringOtherApps:YES]; [(VIMSession *)self.controller configureMachine:sender]; }
- (void)shutDown:(id)sender { [NSApp activateIgnoringOtherApps:YES]; [self showDesktop]; [(VIMSession *)self.controller shutdown:sender]; }

#pragma mark Windows einrichten
- (void)checkAgent {
    self.installing = YES; VIMQMPConnection *c = [[VIMQMPConnection alloc] initWithGuestAgentSocketPath:_agent]; _installer = c;
    __block BOOL answered = NO;
    void (^result)(BOOL) = ^(BOOL up) {
        if (answered) return;
        answered = YES; [c close]; if (self->_installer == c) self->_installer = nil;
        self.installing = NO; self->_waiting = NSDate.date;
        // Windows startet noch oder der Gast-Agent fehlt. Der Desktop bleibt sichtbar und die App versucht es weiter.
        if (up && self.engaged && !self.ready) [self offerInstall];
        else if (!up && self.preparing && !self.ready) [self failed:VIMLocalized(@"fw.detach.sign-in", @"Sign in to Windows first. If you are signed in, check that the QEMU guest agent is installed in Windows.")];
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ result(NO); });
    [c connectWithCompletion:^(NSError *error) {
        if (error) { result(NO); return; }
        // Erst wenn jemand angemeldet ist, kann der Helfer laufen.
        [c execute:@"guest-get-users" arguments:@{} completion:^(id users, NSError *failure) { result(!failure && [users isKindOfClass:NSArray.class] && [users count]); }];
    }];
}
- (void)offerInstall {
    self.installing = YES;
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.programs.setup-title", @"Set up Windows for program windows?");
    a.informativeText = VIMLocalized(@"fw.programs.setup-detail", @"Fensterwerk installs a small helper in “C:\\Program Files\\Fensterwerk”. It starts when you sign in to Windows, reports open windows to this Mac and moves or closes them. It does not use the network.");
    [a addButtonWithTitle:VIMLocalized(@"fw.programs.setup", @"Set Up")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    VIMPresentAlert(a, self.desktop, ^(NSModalResponse r) {
        self.installing = NO;
        if (r == NSAlertFirstButtonReturn && self.engaged) [self install]; else [self abandon];
    });
}
- (void)failed:(NSString *)reason {
    [_installer close]; _installer = nil; self.installing = NO; [self note:reason]; [self abandon];
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.programs.setup-failed", @"Windows could not be set up"); a.informativeText = reason; VIMPresentAlert(a, self.desktop, nil);
}
/// Legt den Quelltext ueber den Gast-Agenten in Windows ab. Windows uebersetzt ihn mit seinem eigenen Compiler.
- (void)install {
    self.installing = YES; self.ready = NO;
    NSData *source = [NSData dataWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Zusatz/pjfenster.cs"]];
    NSString *silent = VIMLocalized(@"fw.programs.agent-silent", @"The guest agent in Windows does not respond. Check that the QEMU guest agent is installed and Windows has finished starting.");
    if (!source.length) { [self failed:VIMLocalized(@"fw.programs.source-missing", @"pjfenster.cs is missing from the app.")]; return; }
    NSString *temporary = [NSString stringWithFormat:@"C:\\Windows\\Temp\\pjfenster-%@.cs", NSUUID.UUID.UUIDString];
    VIMQMPConnection *c = [[VIMQMPConnection alloc] initWithGuestAgentSocketPath:_agent]; _installer = c;
    [c connectWithCompletion:^(NSError *error) {
        if (error) { [self failed:silent]; return; }
        [c execute:@"guest-file-open" arguments:@{@"path": temporary, @"mode": @"wb"} completion:^(id handle, NSError *e1) {
            if (e1 || ![handle isKindOfClass:NSNumber.class]) { [self failed:e1.localizedDescription ?: silent]; return; }
            [c execute:@"guest-file-write" arguments:@{@"handle": handle, @"buf-b64": [source base64EncodedStringWithOptions:0]} completion:^(id written, NSError *e2) {
                [c execute:@"guest-file-close" arguments:@{@"handle": handle} completion:^(id closed, NSError *e3) {
                    if (e2 || e3 || ![written isKindOfClass:NSDictionary.class] || ![written[@"count"] isEqual:@(source.length)]) { [self failed:(e2 ?: e3).localizedDescription ?: silent]; return; }
                    [self compile:temporary connection:c];
                }];
            }];
        }];
    }];
}
- (void)compile:(NSString *)temporary connection:(VIMQMPConnection *)c {
    // Die Aufgabe laeuft fuer jeden, der sich anmeldet (S-1-5-32-545), mit dessen hoechsten Rechten: Nur damit darf der Helfer den Anschluss oeffnen und Fenster bewegen, die als Administrator laufen.
    NSString *script = [NSString stringWithFormat:@"$ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue';[Console]::OutputEncoding=[Text.Encoding]::UTF8\n"
        "$s='%@';$n='Fensterwerk Fenster';$d=\"$env:ProgramFiles\\Fensterwerk\";New-Item -ItemType Directory $d -Force|Out-Null\n"
        "Stop-ScheduledTask $n -EA 0;Get-Process pjfenster -EA 0|Stop-Process -Force;Start-Sleep 1\n"
        "$f=\"$env:SystemRoot\\Microsoft.NET\\Framework64\\v4.0.30319\";if(-not(Test-Path \"$f\\csc.exe\")){$f=\"$env:SystemRoot\\Microsoft.NET\\Framework\\v4.0.30319\"}\n"
        "$o=& \"$f\\csc.exe\" /nologo /optimize /target:winexe /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll /r:Microsoft.CSharp.dll \"/out:$d\\pjfenster.exe\" $s\n"
        "$e=$LASTEXITCODE;Remove-Item $s -Force;if($e -ne 0){Write-Output \"$o\";exit 4}\n"
        "$p=New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest\n"
        "$t=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -Priority 4\n"
        "Register-ScheduledTask $n -Action (New-ScheduledTaskAction -Execute \"$d\\pjfenster.exe\") -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $p -Settings $t -Force|Out-Null\n"
        "Start-ScheduledTask $n;Write-Output EINGERICHTET", temporary];
    NSString *encoded = [[script dataUsingEncoding:NSUTF16LittleEndianStringEncoding] base64EncodedStringWithOptions:0];
    [c execute:@"guest-exec" arguments:@{@"path": @"powershell.exe", @"arg": @[@"-NoProfile", @"-NonInteractive", @"-OutputFormat", @"Text", @"-EncodedCommand", encoded], @"capture-output": @YES} completion:^(id result, NSError *error) {
        NSNumber *pid = [result isKindOfClass:NSDictionary.class] ? result[@"pid"] : nil;
        if (![pid isKindOfClass:NSNumber.class]) { [self failed:error.localizedDescription ?: VIMLocalized(@"fw.unknown-error", @"Unknown error.")]; return; }
        [self poll:c pid:pid until:[NSDate dateWithTimeIntervalSinceNow:120]];
    }];
}
- (void)poll:(VIMQMPConnection *)c pid:(NSNumber *)pid until:(NSDate *)end {
    [c execute:@"guest-exec-status" arguments:@{@"pid": pid} completion:^(id r, NSError *error) {
        if (self->_installer != c) return;
        if (error || ![r isKindOfClass:NSDictionary.class] || (![r[@"exited"] boolValue] && end.timeIntervalSinceNow < 0)) { [self failed:error.localizedDescription ?: VIMLocalized(@"fw.programs.setup-timeout", @"Windows did not finish within two minutes.")]; return; }
        if (![r[@"exited"] boolValue]) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self poll:c pid:pid until:end]; }); return; }
        NSMutableString *text = [NSMutableString string];
        for (NSString *key in @[@"out-data", @"err-data"]) { NSData *d = [r[key] isKindOfClass:NSString.class] ? [[NSData alloc] initWithBase64EncodedString:r[key] options:0] : nil; [text appendString:d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"" : @""]; }
        if (![r[@"exitcode"] isEqual:@0] || [text rangeOfString:@"EINGERICHTET"].location == NSNotFound) { [self failed:text.length ? VIMFWText(text, 600) : VIMLocalized(@"fw.unknown-error", @"Unknown error.")]; return; }
        [c close]; self->_installer = nil; self.installing = NO; self->_waiting = NSDate.date;
        [VIMFWProtocol machine:self.machine.URL note:VIMLocalized(@"fw.programs.setup-log", @"Windows set up for program windows (helper in C:\\Program Files\\Fensterwerk, starts at sign-in)")];
        [self->_link send:@{@"t": @"hello"}];
    }];
}
@end
