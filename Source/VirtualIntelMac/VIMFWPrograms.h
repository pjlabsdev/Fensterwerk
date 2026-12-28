// Fensterwerk (PJ Labs): Nachrichten von pjfenster.exe pruefen und Windows-Pixel in Mac-Punkte umrechnen, fuer "Nur Windows-Programme" und abgekoppelte Fenster.
// Nur Foundation, damit Source/tests/test-fensterwerk-programme.m die Regeln ohne App und ohne VM prueft. Windows gilt dabei als fremde Quelle.
#pragma once
#import <Foundation/Foundation.h>

static const NSInteger VIMFWProgramsVersion = 3;
static NSString *const VIMFWProgramsPort = @"dev.pjlabs.fensterwerk.fenster";
static const NSUInteger VIMFWProgramsLineLimit = 1 << 20, VIMFWProgramsWindowLimit = 200;

/// Trennt den Datenstrom in Zeilen. Der Rest bleibt in buffer. Eine Zeile ueber der Grenze wird verworfen.
static inline NSArray<NSData *> *VIMFWProgramsLines(NSMutableData *buffer, NSData *data) {
    [buffer appendData:data];
    NSMutableArray *lines = [NSMutableArray array]; NSUInteger start = 0; const char *bytes = buffer.bytes;
    for (NSUInteger i = buffer.length - MIN(buffer.length, data.length); i < buffer.length; i++)
        if (bytes[i] == '\n') { if (i > start) [lines addObject:[buffer subdataWithRange:NSMakeRange(start, i - start)]]; start = i + 1; }
    [buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
    // Der Rest einer verworfenen Zeile darf nicht als neue Nachricht gelten: Das Zeichen davor macht sie ungueltig.
    if (buffer.length > VIMFWProgramsLineLimit) [buffer setData:[NSData dataWithBytes:"!" length:1]];
    return lines;
}
static inline BOOL VIMFWNumber(id value, long long low, long long high) {
    // Beide Lesarten muessen passen: Bei Zahlen ueber 64 Bit weicht longLongValue von doubleValue ab, mit dem spaeter gerechnet wird.
    return [value isKindOfClass:NSNumber.class] && [value longLongValue] >= low && [value longLongValue] <= high && [value doubleValue] >= low && [value doubleValue] <= high;
}
static inline NSString *VIMFWText(id value, NSUInteger limit) {
    return [value isKindOfClass:NSString.class] ? ([value length] > limit ? [value substringToIndex:[value rangeOfComposedCharacterSequenceAtIndex:limit].location] : value) : nil;
}
/// Eine gepruefte Nachricht oder nil. Fensterlisten enthalten nur Fenster mit gueltigen Zahlen, jede Nummer einmal.
static inline NSDictionary *VIMFWProgramsMessage(NSData *line) {
    NSDictionary *m = line.length <= VIMFWProgramsLineLimit ? [NSJSONSerialization JSONObjectWithData:line options:0 error:nil] : nil;
    if (![m isKindOfClass:NSDictionary.class] || ![m[@"t"] isKindOfClass:NSString.class]) return nil;
    NSString *kind = m[@"t"];
    if ([kind isEqual:@"hello"]) return VIMFWNumber(m[@"v"], 1, 1000) ? m : nil;
    if ([kind isEqual:@"icon"]) return [m[@"id"] isKindOfClass:NSString.class] && [m[@"id"] length] <= 1000 && [m[@"png"] isKindOfClass:NSString.class] ? m : nil;
    if ([kind isEqual:@"unknown"]) return [m[@"id"] isKindOfClass:NSString.class] && [m[@"id"] length] <= 1000 ? m : nil;
    if ([kind isEqual:@"alive"] || [kind isEqual:@"left"] || [kind isEqual:@"problem"]) return m;
    if (![m[@"list"] isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *list = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
    if ([kind isEqual:@"programs"]) {
        for (NSDictionary *p in m[@"list"]) {
            NSString *name = [p isKindOfClass:NSDictionary.class] ? VIMFWText(p[@"n"], 200) : nil, *identifier = name ? p[@"id"] : nil;
            if (!name.length || ![identifier isKindOfClass:NSString.class] || !identifier.length || identifier.length > 1000 || [seen containsObject:identifier] || list.count >= 2000) continue;
            [seen addObject:identifier]; [list addObject:@{@"id": identifier, @"n": name}];
        }
        [list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"n"] localizedCaseInsensitiveCompare:b[@"n"]]; }];
        return @{@"t": kind, @"list": list};
    }
    if ([kind isEqual:@"open"]) {
        for (NSDictionary *w in m[@"list"]) {
            NSString *name = [w isKindOfClass:NSDictionary.class] ? VIMFWText(w[@"n"], 300) : nil;
            if (!name.length || !VIMFWNumber(w[@"id"], 1, LLONG_MAX) || [seen containsObject:w[@"id"]] || list.count >= VIMFWProgramsWindowLimit) continue;
            [seen addObject:w[@"id"]]; [list addObject:@{@"id": w[@"id"], @"n": name, @"p": VIMFWText(w[@"p"], 100) ?: @""}];
        }
        return @{@"t": kind, @"list": list};
    }
    if (![kind isEqual:@"windows"] || !VIMFWNumber(m[@"w"], 320, 16384) || !VIMFWNumber(m[@"h"], 200, 16384)) return nil;
    for (NSDictionary *w in m[@"list"]) {
        if (![w isKindOfClass:NSDictionary.class] || !VIMFWNumber(w[@"id"], 1, LLONG_MAX) || [seen containsObject:w[@"id"]] || list.count >= VIMFWProgramsWindowLimit) continue;
        BOOL small = [w[@"min"] isEqual:@1];
        if (!VIMFWNumber(w[@"x"], -65536, 65536) || !VIMFWNumber(w[@"y"], -65536, 65536) || !VIMFWNumber(w[@"w"], small ? 0 : 1, 16384) || !VIMFWNumber(w[@"h"], small ? 0 : 1, 16384)) continue;
        NSMutableDictionary *clean = [@{@"id": w[@"id"], @"n": VIMFWText(w[@"n"], 300) ?: @"", @"p": VIMFWText(w[@"p"], 100) ?: @""} mutableCopy];
        for (NSString *key in @[@"x", @"y", @"w", @"h"]) clean[key] = w[key];
        for (NSString *key in @[@"main", @"dialog", @"min", @"max", @"size", @"top"]) if ([w[key] isEqual:@1]) clean[key] = @1;
        if (VIMFWNumber(w[@"round"], 1, 64)) clean[@"round"] = w[@"round"];
        if (VIMFWNumber(w[@"owner"], 1, LLONG_MAX)) clean[@"owner"] = w[@"owner"];
        if (VIMFWNumber(w[@"out"], 1, LLONG_MAX)) clean[@"out"] = w[@"out"];
        [seen addObject:w[@"id"]]; [list addObject:clean];
    }
    NSMutableDictionary *out = [@{@"t": kind, @"w": m[@"w"], @"h": m[@"h"], @"list": list} mutableCopy];
    if (VIMFWNumber(m[@"front"], 1, LLONG_MAX)) out[@"front"] = m[@"front"];
    if (VIMFWNumber(m[@"moving"], 1, LLONG_MAX)) out[@"moving"] = m[@"moving"];
    if (VIMFWNumber(m[@"seq"], 1, INT_MAX)) out[@"seq"] = m[@"seq"];
    if ([m[@"secure"] isEqual:@1]) out[@"secure"] = @1;
    return out;
}

/// Punkte des Macs je Windows-Pixel, wenn der Windows-Schirm in area liegt. Beide Achsen gleich, damit nichts verzerrt.
static inline CGFloat VIMFWProgramsScale(NSSize guest, NSRect area) {
    return guest.width > 0 && guest.height > 0 ? MIN(NSWidth(area) / guest.width, NSHeight(area) / guest.height) : 1;
}
static inline BOOL VIMFWProgramsSameRect(NSRect a, NSRect b, CGFloat tolerance) {
    return fabs(a.origin.x - b.origin.x) <= tolerance && fabs(a.origin.y - b.origin.y) <= tolerance && fabs(a.size.width - b.size.width) <= tolerance && fabs(a.size.height - b.size.height) <= tolerance;
}
/// Windows zaehlt von oben links, der Mac von unten links. Der Windows-Schirm beginnt oben links in area.
static inline NSRect VIMFWProgramsFrame(NSRect pixels, NSSize guest, NSRect area) {
    CGFloat s = VIMFWProgramsScale(guest, area);
    return NSMakeRect(NSMinX(area) + pixels.origin.x * s, NSMaxY(area) - (pixels.origin.y + pixels.size.height) * s, pixels.size.width * s, pixels.size.height * s);
}
static inline NSRect VIMFWProgramsPixels(NSRect frame, NSSize guest, NSRect area) {
    CGFloat s = VIMFWProgramsScale(guest, area);
    return NSMakeRect(round((NSMinX(frame) - NSMinX(area)) / s), round((NSMaxY(area) - NSMaxY(frame)) / s), round(NSWidth(frame) / s), round(NSHeight(frame) / s));
}
/// Stelle auf dem Windows-Schirm fuer das Tablett von QEMU, 0 bis 32767. Ausserhalb gilt der Rand, damit ein Ziehen dort weiterlaeuft.
static inline NSPoint VIMFWProgramsPointer(NSPoint point, NSSize guest, NSRect area) {
    CGFloat s = VIMFWProgramsScale(guest, area), x = (point.x - NSMinX(area)) / s / guest.width, y = (NSMaxY(area) - point.y) / s / guest.height;
    return NSMakePoint(floor(MAX(0, MIN(1, x)) * 32767), floor(MAX(0, MIN(1, y)) * 32767));
}
static inline NSRect VIMFWProgramsRect(NSDictionary *w) { return NSMakeRect([w[@"x"] doubleValue], [w[@"y"] doubleValue], [w[@"w"] doubleValue], [w[@"h"] doubleValue]); }

#pragma mark Abgekoppelte Fenster
// Windows bekommt einen hoeheren Schirm. Das VM-Fenster zeigt den unteren Teil, in den verborgenen Zeilen darueber liegen die abgekoppelten Fenster, wo nichts sie verdeckt.
static const CGFloat VIMFWSplitScreenLimit = 2880, VIMFWSplitLeast = 300, VIMFWSplitEdge = 24, VIMFWSplitGap = 32;
/// Verborgene Zeilen ueber einem Desktop dieser Hoehe, 0 ohne genug Platz. Gerade Zahl, wie die Aufloesung.
static inline NSInteger VIMFWSplitRows(CGFloat height) {
    CGFloat rows = floor(MIN(height, VIMFWSplitScreenLimit - height) / 2) * 2;
    return height > 0 && rows >= VIMFWSplitLeast ? (NSInteger)rows : 0;
}
/// Desktop einer VM ohne Grafiktreiber, die gleich mit dem hoeheren Schirm startet: so gross wie das VM-Fenster. Die Firmware nimmt nur Breiten, die durch 8 teilbar sind.
static inline NSSize VIMFWFixedDesktop(NSSize window) {
    return NSMakeSize(floor(MIN(2560, MAX(1280, window.width)) / 8) * 8, floor(MIN(1600, MAX(800, window.height)) / 2) * 2);
}
/// Groesste Flaeche fuer ein Fenster, dessen linke obere Ecke bleibt: bis zum naechsten Nachbarn rechts und bis zum Ende des Streifens.
static inline NSSize VIMFWSplitRoom(NSPoint corner, NSArray<NSValue *> *others, NSSize strip) {
    CGFloat right = strip.width - VIMFWSplitEdge;
    for (NSValue *v in others) { NSRect o = v.rectValue; if (NSMinX(o) >= corner.x) right = MIN(right, NSMinX(o) - VIMFWSplitGap); }
    return NSMakeSize(MAX(0, right - corner.x), MAX(0, strip.height - VIMFWSplitEdge - corner.y));
}
/// Platz im Streifen fuer ein weiteres Fenster, wenn noetig kleiner als gewuenscht. NSZeroRect: kein Platz. Der Abstand nach oben verhindert, dass Windows beim Ziehen maximiert.
static inline NSRect VIMFWSplitSlot(NSArray<NSValue *> *others, NSSize want, NSSize strip) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray arrayWithObject:@(VIMFWSplitEdge)]; NSRect best = NSZeroRect;
    for (NSValue *v in others) [starts addObject:@(NSMaxX(v.rectValue) + VIMFWSplitGap)];
    [starts sortUsingSelector:@selector(compare:)];
    for (NSNumber *start in starts) {
        NSPoint corner = NSMakePoint(start.doubleValue, VIMFWSplitEdge); BOOL taken = NO;
        for (NSValue *v in others) if (corner.x >= NSMinX(v.rectValue) && corner.x < NSMaxX(v.rectValue) + VIMFWSplitGap) taken = YES;
        if (taken) continue;
        NSSize room = VIMFWSplitRoom(corner, others, strip); NSRect slot = NSMakeRect(corner.x, corner.y, MIN(want.width, room.width), MIN(want.height, room.height));
        if (slot.size.width >= want.width) return slot;
        if (slot.size.width >= VIMFWSplitLeast && slot.size.width > best.size.width) best = slot;
    }
    return best;
}
/// Wo der ganze Windows-Schirm auf dem Mac laege, wenn das Fenster mit der Lage pixels in Windows links oben in frame beginnt. Damit gelten fuer jedes abgekoppelte Fenster dieselben Umrechnungen wie oben.
static inline NSRect VIMFWSplitArea(NSRect frame, NSRect pixels, NSSize guest, CGFloat scale) {
    CGFloat height = guest.height * scale;
    return NSMakeRect(NSMinX(frame) - pixels.origin.x * scale, NSMaxY(frame) + pixels.origin.y * scale - height, guest.width * scale, height);
}

/// Kurzbefehle, die in Programmfenstern beim Mac bleiben, damit sie sich wie Mac-Fenster verhalten: "close", "hide", "minimize" oder nil.
static inline NSString *VIMFWProgramsShortcut(NSString *key, BOOL command, BOOL others) {
    if (!command || others) return nil;
    return @{@"w": @"close", @"q": @"close", @"h": @"hide", @"m": @"minimize"}[key.lowercaseString ?: @""];
}
