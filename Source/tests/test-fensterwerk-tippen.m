// Prueft Zeichen ohne Tasten (Fernsteuerung vom Handy) ohne App und ohne VM.
#import "VIMFWTyping.h"
static int failed, checks;
static void Is(id got, id want, NSString *what) {
    checks++; if (got == want || [got isEqual:want]) return;
    failed++; fprintf(stderr, "FEHLER %s: %s statt %s\n", what.UTF8String, [got description].UTF8String, [want description].UTF8String);
}
static NSString *Keys(NSString *c, BOOL german) { return [VIMFWTypingKeys(c, german) componentsJoinedByString:@"+"]; }
int main(void) { @autoreleasepool {
    Is(@(VIMFWTypedText(0, @"7", YES, NO)), @YES, @"Ziffer aus der Fernsteuerung"); Is(@(VIMFWTypedText(0, @"a", YES, NO)), @YES, @"a aus der Fernsteuerung");
    Is(@(VIMFWTypedText(0, @"a", NO, NO)), @NO, @"Echte Taste A"); Is(@(VIMFWTypedText(0, @"7", NO, NO)), @YES, @"Ziffer mit Tastencode 0"); Is(@(VIMFWTypedText(18, @"1", YES, NO)), @NO, @"Echte Taste aus der Fernsteuerung");
    Is(@(VIMFWTypedText(0, @"a", YES, YES)), @NO, @"Cmd+A bleibt ein Kurzbefehl"); Is(@(VIMFWTypedText(0, @"", YES, NO)), @NO, @"Ohne Text");
    Is(Keys(@"0", YES), @"0", @"Null"); Is(Keys(@"y", YES), @"z", @"y deutsch"); Is(Keys(@"Z", YES), @"shift+y", @"Z deutsch"); Is(Keys(@"@", YES), @"alt_r+q", @"@ deutsch"); Is(Keys(@"ß", YES), @"minus", @"ß"); Is(Keys(@"Ä", YES), @"shift+apostrophe", @"Ä");
    Is(Keys(@"/", YES), @"shift+7", @"/ deutsch"); Is(Keys(@"=", YES), @"shift+0", @"= deutsch"); Is(Keys(@"|", YES), @"alt_r+less", @"| deutsch"); Is(Keys(@"\\", YES), @"alt_r+minus", @"Rueckstrich deutsch");
    Is(Keys(@"y", NO), @"y", @"y englisch"); Is(Keys(@"@", NO), @"shift+2", @"@ englisch"); Is(Keys(@"~", NO), @"shift+grave_accent", @"~ englisch"); Is(Keys(@"?", NO), @"shift+slash", @"? englisch"); Is(Keys(@")", NO), @"shift+0", @") englisch");
    Is(Keys(@"\n", YES), @"ret", @"Eingabe"); Is(VIMFWTypingKeys(@"漢", YES), nil, @"Unbekanntes Zeichen");
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed != 0;
} }
