// Prueft die Nachrichten von pjfenster.exe und die Umrechnung der Fenster ohne App und ohne VM.
#import "VIMFWPrograms.h"
static int failed, checks;
static void Is(id got, id want, NSString *what) {
    checks++; if (got == want || [got isEqual:want]) return;
    failed++; fprintf(stderr, "FEHLER %s: %s statt %s\n", what.UTF8String, [got description].UTF8String, [want description].UTF8String);
}
static void Same(NSRect got, NSRect want, NSString *what) { Is(@(VIMFWProgramsSameRect(got, want, 1e-6)), @YES, [NSString stringWithFormat:@"%@: %@ statt %@", what, NSStringFromRect(got), NSStringFromRect(want)]); }
static NSDictionary *Message(id value) { return VIMFWProgramsMessage([NSJSONSerialization dataWithJSONObject:value options:0 error:nil]); }
static NSData *Text(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

int main(void) { @autoreleasepool {
    // Zeilen
    NSMutableData *buffer = [NSMutableData data];
    Is(VIMFWProgramsLines(buffer, Text(@"{\"a\":")), @[], @"Halbe Zeile wartet");
    Is(VIMFWProgramsLines(buffer, Text(@"1}\n\n{\"b\"")), @[Text(@"{\"a\":1}")], @"Zeile ueber zwei Stuecke, leere Zeile faellt weg");
    Is(VIMFWProgramsLines(buffer, Text(@":2}\nx\n")), (@[Text(@"{\"b\":2}"), Text(@"x")]), @"Zwei Zeilen in einem Stueck"); Is(@(buffer.length), @0, @"Nichts bleibt uebrig");
    [buffer appendData:[NSMutableData dataWithLength:VIMFWProgramsLineLimit]]; VIMFWProgramsLines(buffer, Text(@"x")); Is(@(buffer.length), @0, @"Zu lange Zeile verworfen");

    // Fensterliste
    NSDictionary *w = @{@"id": @66, @"p": @"notepad", @"n": @"Büro – Editor", @"x": @100, @"y": @50, @"w": @800, @"h": @600, @"main": @1, @"size": @1, @"round": @16, @"fremd": @"x"};
    NSDictionary *m = Message(@{@"t": @"windows", @"w": @2560, @"h": @1440, @"front": @66, @"list": @[w, w, @{@"id": @0, @"x": @0, @"y": @0, @"w": @1, @"h": @1}, @{@"id": @7, @"x": @"a", @"y": @0, @"w": @1, @"h": @1}, @{@"id": @8, @"x": @0, @"y": @0, @"w": @0, @"h": @9}, @5,
        @{@"id": @9, @"x": @-32000, @"y": @-32000, @"w": @0, @"h": @0, @"min": @1, @"main": @1}]});
    Is([m[@"list"] valueForKey:@"id"], (@[@66, @9]), @"Nur gueltige Fenster, jedes einmal"); Is(m[@"list"][0][@"n"], @"Büro – Editor", @"Titel"); Is(m[@"list"][0][@"fremd"], nil, @"Unbekanntes faellt weg"); Is(m[@"front"], @66, @"Vorderstes Fenster");
    for (id bad in @[@[], @{}, @{@"t": @5}, @{@"t": @"windows"}, @{@"t": @"windows", @"w": @0, @"h": @1440, @"list": @[]}, @{@"t": @"hello"}, @{@"t": @"icon", @"id": @"a"}, @{@"t": @"boese", @"list": @[]}]) Is(Message(bad), nil, [bad description]);
    Is(VIMFWProgramsMessage(Text(@"kein JSON")), nil, @"Kein JSON"); Is(Message(@{@"t": @"hello", @"v": @1})[@"v"], @1, @"Begruessung");
    NSString *long_ = [@"" stringByPaddingToLength:5000 withString:@"ä" startingAtIndex:0];
    Is(@([Message(@{@"t": @"windows", @"w": @800, @"h": @600, @"list": @[@{@"id": @1, @"n": long_, @"x": @0, @"y": @0, @"w": @9, @"h": @9}]})[@"list"][0][@"n"] length]), @300, @"Langer Titel gekuerzt");
    NSArray *programs = Message(@{@"t": @"programs", @"list": @[@{@"id": @"b", @"n": @"Zeichnen"}, @{@"id": @"a", @"n": @"Editor"}, @{@"id": @"a", @"n": @"Doppelt"}, @{@"id": @"", @"n": @"x"}, @{@"id": @"c"}]})[@"list"];
    Is([programs valueForKey:@"n"], (@[@"Editor", @"Zeichnen"]), @"Programme sortiert und geprueft");

    // Retina: 2880x1700 Pixel auf 1440x850 Punkten, darunter das Dock (y 80)
    NSSize guest = NSMakeSize(2880, 1700); NSRect area = NSMakeRect(0, 80, 1440, 850);
    NSRect frame = VIMFWProgramsFrame(NSMakeRect(200, 100, 1600, 1200), guest, area); Same(frame, NSMakeRect(100, 280, 800, 600), @"Fenster auf dem Mac");
    Same(VIMFWProgramsPixels(frame, guest, area), NSMakeRect(200, 100, 1600, 1200), @"Hin und zurueck");
    Same(VIMFWProgramsFrame(NSMakeRect(0, 0, 2880, 1700), guest, area), area, @"Maximiert fuellt den Bereich");
    Is(NSStringFromPoint(VIMFWProgramsPointer(NSMakePoint(0, 930), guest, area)), NSStringFromPoint(NSMakePoint(0, 0)), @"Zeiger oben links");
    Is(NSStringFromPoint(VIMFWProgramsPointer(NSMakePoint(5000, -500), guest, area)), NSStringFromPoint(NSMakePoint(32767, 32767)), @"Zeiger ausserhalb bleibt am Rand");
    Is(NSStringFromPoint(VIMFWProgramsPointer(NSMakePoint(720, 505), guest, area)), NSStringFromPoint(NSMakePoint(16383, 16383)), @"Zeiger in der Mitte");
    // Anderes Seitenverhaeltnis: Der Windows-Schirm behaelt seine Form
    Same(VIMFWProgramsFrame(NSMakeRect(0, 0, 1000, 1000), NSMakeSize(1000, 1000), NSMakeRect(0, 0, 1440, 900)), NSMakeRect(0, 0, 900, 900), @"Quadrat bleibt Quadrat");
    // Kurzbefehle
    Is(VIMFWProgramsShortcut(@"q", YES, NO), @"close", @"Cmd+Q schliesst das Programmfenster"); Is(VIMFWProgramsShortcut(@"c", YES, NO), nil, @"Cmd+C geht an Windows"); Is(VIMFWProgramsShortcut(@"q", YES, YES), nil, @"Mit weiterer Taste"); Is(VIMFWProgramsShortcut(@"q", NO, NO), nil, @"Ohne Cmd");
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed != 0;
} }
