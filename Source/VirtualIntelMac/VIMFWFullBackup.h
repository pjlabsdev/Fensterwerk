// Fensterwerk (PJ Labs): Sicherung einer ganzen VM als .fewx und Wiederherstellen daraus. Das Format steht in VIMFWArchive.h.
#import <Cocoa/Cocoa.h>
@class VIMMachine;
NS_ASSUME_NONNULL_BEGIN
extern NSString *const VIMFWArchiveExtension;
@interface VIMFWFullBackup : NSObject
/// Fragt nach dem Ziel, sichert die ausgeschaltete VM und prueft die fertige Datei.
+ (void)saveMachine:(VIMMachine *)machine window:(nullable NSWindow *)window;
/// Fragt nach der Sicherung.
+ (void)chooseForWindow:(nullable NSWindow *)window;
/// Fragt, wohin die VM soll, und stellt sie wieder her. Die Sicherung bleibt.
+ (void)restoreFile:(NSURL *)file window:(nullable NSWindow *)window;
@end
NS_ASSUME_NONNULL_END
