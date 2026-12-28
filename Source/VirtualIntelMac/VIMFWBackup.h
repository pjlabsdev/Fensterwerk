// Fensterwerk (PJ Labs): Einstellungen als .fensterwerk-Datei sichern, importieren und den Import zuruecknehmen.
#import <Cocoa/Cocoa.h>
@class VIMMachine;
NS_ASSUME_NONNULL_BEGIN
@interface VIMFWBackup : NSObject
/// machine: vorausgewaehlte VM oder nil. machines: alle VMs der Bibliothek.
+ (void)saveMachine:(nullable VIMMachine *)machine library:(NSArray<VIMMachine *> *)machines window:(nullable NSWindow *)window;
/// Waehlt eine Datei und zeigt sie zum Vergleich. target ist als Ziel vorausgewaehlt.
+ (void)chooseForMachine:(nullable VIMMachine *)target library:(NSArray<VIMMachine *> *)machines window:(nullable NSWindow *)window;
+ (void)openFile:(NSURL *)file target:(nullable VIMMachine *)target library:(NSArray<VIMMachine *> *)machines window:(nullable NSWindow *)window;
+ (BOOL)canUndoForMachine:(VIMMachine *)machine;
+ (void)undoForMachine:(VIMMachine *)machine window:(nullable NSWindow *)window;
/// Ohne Oberflaeche, auch fuer die Tests. Sichert den vorherigen Stand der geaenderten Werte und schreibt dann alle oder keinen.
+ (BOOL)applySettings:(NSDictionary *)settings toMachine:(VIMMachine *)machine source:(NSString *)source error:(NSError **)error;
+ (BOOL)revertMachine:(VIMMachine *)machine error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
