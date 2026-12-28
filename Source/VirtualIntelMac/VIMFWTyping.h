#pragma once
// Text ohne Tasten: Fernsteuerungen wie RustDesk schicken vom Handy nur Zeichen, immer mit Tastencode 0 und ohne Loslassen.
// Die VM braucht Tasten. Reine Foundation, damit der Test ohne App laeuft.
#import <Foundation/Foundation.h>

/// YES, wenn das Ereignis nur Text traegt. Tastencode 0 ist sonst die Taste A.
static inline BOOL VIMFWTypedText(unsigned short keyCode, NSString *characters, BOOL synthetic, BOOL shortcut) {
    if (keyCode || !characters.length || shortcut) return NO;
    return synthetic || characters.length > 1 || [NSCharacterSet.decimalDigitCharacterSet characterIsMember:[characters characterAtIndex:0]];
}
static inline void VIMFWTypingRow(NSMutableDictionary *map, NSString *characters, NSArray<NSString *> *keys, NSString *modifier) {
    for (NSUInteger i = 0; i < characters.length; i++) map[[characters substringWithRange:NSMakeRange(i, 1)]] = modifier ? @[modifier, keys[i]] : @[keys[i]];
}
/// Nur auf dem Hauptthread. QEMU-Tasten fuer ein Zeichen, Umschalttaste zuerst. nil, wenn die Belegung es nicht mit einem Druck kennt.
static inline NSArray<NSString *> *VIMFWTypingKeys(NSString *character, BOOL german) {
    static NSDictionary *maps[2];
    if (!maps[german]) {
        NSMutableDictionary *m = [NSMutableDictionary dictionary]; NSArray *digits = [@"1 2 3 4 5 6 7 8 9 0" componentsSeparatedByString:@" "];
        for (unichar c = 'a'; c <= 'z'; c++) {
            NSString *letter = [NSString stringWithCharacters:&c length:1], *key = german && c == 'y' ? @"z" : german && c == 'z' ? @"y" : letter;
            m[letter] = @[key]; m[letter.uppercaseString] = @[@"shift", key];
        }
        VIMFWTypingRow(m, @"1234567890", digits, nil);
        NSArray *signs = [(german ? @"minus bracket_left bracket_right semicolon apostrophe backslash comma dot slash less" : @"minus equal bracket_left bracket_right semicolon apostrophe backslash comma dot slash grave_accent") componentsSeparatedByString:@" "];
        if (german) {
            VIMFWTypingRow(m, @"ßü+öä#,.-<", signs, nil); VIMFWTypingRow(m, @"?Ü*ÖÄ';:_>", signs, @"shift"); VIMFWTypingRow(m, @"!\"§$%&/()=", digits, @"shift");
            VIMFWTypingRow(m, @"²³{[]}", @[@"2", @"3", @"7", @"8", @"9", @"0"], @"alt_r"); VIMFWTypingRow(m, @"@€µ\\~|", @[@"q", @"e", @"m", @"minus", @"bracket_right", @"less"], @"alt_r"); m[@"°"] = @[@"shift", @"grave_accent"];
        } else { VIMFWTypingRow(m, @"-=[];'\\,./`", signs, nil); VIMFWTypingRow(m, @"_+{}:\"|<>?~", signs, @"shift"); VIMFWTypingRow(m, @"!@#$%^&*()", digits, @"shift"); }
        m[@" "] = m[@"\u00a0"] = @[@"spc"]; m[@"\n"] = m[@"\r"] = @[@"ret"]; m[@"\t"] = @[@"tab"];
        maps[german] = m;
    }
    return maps[german][character];
}
