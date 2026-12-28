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
    [buffer appendData:[NSMutableData dataWithLength:VIMFWProgramsLineLimit]]; VIMFWProgramsLines(buffer, Text(@"x")); Is(@(buffer.length), @1, @"Zu lange Zeile verworfen");
        Is(@(VIMFWProgramsMessage(VIMFWProgramsLines(buffer, Text(@"{\"t\":\"left\"}\n")).firstObject) != nil), @NO, @"Der Rest einer verworfenen Zeile gilt nicht"); Is(@(buffer.length), @0, @"Danach geht es normal weiter");
        Is(@(VIMFWProgramsMessage(Text(@"{\"t\":\"windows\",\"w\":1920,\"h\":1080,\"list\":[{\"id\":1,\"x\":0,\"y\":18446744073709551615,\"w\":100,\"h\":100}]}"))[@"list"] count] , @0, @"Zahl ueber 64 Bit faellt weg");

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
    // Abgekoppelte Fenster
    m = Message(@{@"t": @"open", @"list": @[@{@"id": @5, @"n": @"Editor", @"p": @"notepad"}, @{@"id": @5, @"n": @"Doppelt"}, @{@"id": @6, @"n": @""}, @{@"n": @"Ohne Nummer"}, @7]});
    Is(m[@"list"], (@[@{@"id": @5, @"n": @"Editor", @"p": @"notepad"}]), @"Offene Fenster geprueft");
    m = Message(@{@"t": @"windows", @"w": @800, @"h": @1200, @"seq": @3, @"list": @[@{@"id": @5, @"out": @5, @"x": @0, @"y": @0, @"w": @9, @"h": @9}, @{@"id": @6, @"out": @"5", @"x": @0, @"y": @0, @"w": @9, @"h": @9}]});
    Is(m[@"seq"], @3, @"Folgenummer"); Is(m[@"list"][0][@"out"], @5, @"Gehoert zu"); Is(m[@"list"][1][@"out"], nil, @"Nur Zahlen");
    Is(@(VIMFWSplitRows(800)), @800, @"Streifen so hoch wie der Desktop"); Is(@(VIMFWSplitRows(1963)), @916, @"Grenze der Aufloesung, gerade Zahl"); Is(@(VIMFWSplitRows(2700)), @0, @"Kein Platz"); Is(@(VIMFWSplitRows(0)), @0, @"Ohne Groesse");
    NSSize strip = NSMakeSize(2400, 1000); NSRect a = VIMFWSplitSlot(@[], NSMakeSize(900, 700), strip); Same(a, NSMakeRect(24, 24, 900, 700), @"Erstes Fenster");
    NSRect b = VIMFWSplitSlot(@[[NSValue valueWithRect:a]], NSMakeSize(900, 1500), strip); Same(b, NSMakeRect(956, 24, 900, 952), @"Zweites daneben, Hoehe begrenzt");
    NSArray *both = @[[NSValue valueWithRect:b], [NSValue valueWithRect:a]]; Same(VIMFWSplitSlot(both, NSMakeSize(900, 700), strip), NSMakeRect(1888, 24, 488, 700), @"Drittes bekommt den Rest");
    Same(VIMFWSplitSlot([both arrayByAddingObject:[NSValue valueWithRect:NSMakeRect(1888, 24, 488, 700)]], NSMakeSize(900, 700), strip), NSZeroRect, @"Viertes passt nicht");
    Same(VIMFWSplitSlot(@[[NSValue valueWithRect:b]], NSMakeSize(900, 700), strip), a, @"Luecke wird wieder benutzt");
    Is(NSStringFromSize(VIMFWSplitRoom(a.origin, @[[NSValue valueWithRect:b]], strip)), NSStringFromSize(NSMakeSize(900, 952)), @"Vergroessern bis zum Nachbarn");
    guest = NSMakeSize(2400, 2400); frame = NSMakeRect(300, 200, 450, 350); area = VIMFWSplitArea(frame, b, guest, .5); Same(VIMFWProgramsFrame(NSMakeRect(b.origin.x, b.origin.y, 900, 700), guest, area), frame, @"Fenster liegt, wo der Nutzer es hinschiebt");
    Same(VIMFWProgramsFrame(NSMakeRect(b.origin.x + 20, b.origin.y + 60, 200, 100), guest, area), NSMakeRect(310, 470, 100, 50), @"Menue am Fenster");
    Is(NSStringFromPoint(VIMFWProgramsPointer(NSMakePoint(300, 550), guest, area)), NSStringFromPoint(NSMakePoint(floor(956 / 2400. * 32767), floor(24 / 2400. * 32767))), @"Zeiger in der Ecke");
    // Kurzbefehle
    Is(VIMFWProgramsShortcut(@"q", YES, NO), @"close", @"Cmd+Q schliesst das Programmfenster"); Is(VIMFWProgramsShortcut(@"c", YES, NO), nil, @"Cmd+C geht an Windows"); Is(VIMFWProgramsShortcut(@"q", YES, YES), nil, @"Mit weiterer Taste"); Is(VIMFWProgramsShortcut(@"q", NO, NO), nil, @"Ohne Cmd");
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed != 0;
} }
