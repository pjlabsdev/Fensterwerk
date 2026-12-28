// Fensterwerk (PJ Labs): .fewe-Pakete auf diesem Mac zulassen und umwandeln.
#import <Cocoa/Cocoa.h>
@class VIMMachine;
NS_ASSUME_NONNULL_BEGIN
/// Vor jedem Start. Passt Ordner im Benutzerordner an diesen Mac an. Eine .fewe von einem anderen Mac fragt einmal,
/// falls sie Ordner, Abbilder oder das Mikrofon dieses Macs verwenden will. NO mit NSUserCancelledError bei Abbruch.
BOOL VIMFWAdmitMachine(VIMMachine *machine, NSError **error);
BOOL VIMFWCanConvert(VIMMachine *machine);
/// Wandelt eine .vintelmac-VM nach Rueckfrage um. Nur auf Wunsch des Nutzers aufrufen.
void VIMFWOfferConversion(VIMMachine *machine, NSWindow *_Nullable window, void (^_Nullable done)(void));
NS_ASSUME_NONNULL_END
