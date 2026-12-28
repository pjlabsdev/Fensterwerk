// Fensterwerk (PJ Labs): zusaetzliche VM-Einstellungen, Austausch mit Windows,
// Aenderungsprotokoll, Export und MCP-Freigabe. Alles liegt im VM-Paket.
#import <Cocoa/Cocoa.h>
#import "VIMFWIdentity.h"
@class VIMMachine;
NS_ASSUME_NONNULL_BEGIN
/// "1920x1200" -> Breite/Hoehe; NSZeroSize bei leer oder ungueltig.
NSSize VIMFWResolution(id _Nullable value);
/// Die von Fensterwerk ergaenzten Einstellungen mit Vorgaben, fuer Anzeige und MCP.
NSDictionary *VIMFWSummary(NSDictionary *configuration);
/// Einstellungen, die ueber die lokale Schnittstelle (MCP) geaendert werden duerfen.
NSSet<NSString *> *VIMFWRemoteKeys(void);

/// Name einer Einstellung und lesbarer Wert, z. B. fuer Protokoll und Import. nil und NSNull stehen fuer den Standard.
NSString *VIMFWSettingName(NSString *key);
NSString *VIMFWSettingValue(id _Nullable value, NSString *key);

@interface VIMFWProtocol : NSObject
+ (void)machine:(NSURL *)package before:(NSDictionary *)before changes:(NSDictionary *)changes source:(nullable NSString *)source;
+ (void)machine:(NSURL *)package note:(NSString *)note;
+ (NSArray<NSDictionary *> *)entriesForMachine:(NSURL *)package;
/// Herkunft der naechsten Aenderung auf dem Hauptthread, z. B. "Claude (MCP)".
+ (void)performAs:(NSString *)source block:(void (NS_NOESCAPE ^)(void))block;
@end

/// Ordner und Zwischenablage ueber den SPICE-WebDAV-Dienst in Windows.
@interface VIMFWExchange : NSObject
+ (BOOL)wantedForConfiguration:(NSDictionary *)configuration;
/// Grund, warum der Austausch nicht starten kann, oder nil.
+ (nullable NSString *)problemForConfiguration:(NSDictionary *)configuration;
- (instancetype)initWithSocketPath:(NSString *)path;
- (NSArray<NSString *> *)arguments;
- (void)startWithConfiguration:(NSDictionary *)configuration log:(nullable NSFileHandle *)log;
- (void)stop;
@end

/// Menü der gespeicherten Abläufe. Sie laufen über den MCP-Server, aber ohne Claude, mit denselben Rechten und Rückfragen.
@interface VIMFWRecipes : NSObject <NSMenuDelegate>
+ (NSMenu *)menuForMachine:(VIMMachine *)machine;
@end

/// Import der Platte eines eigenen PCs: Datei waehlen, pruefen, bestaetigen, kopieren.
@interface VIMFWImport : NSObject
@property(class, readonly) BOOL active;
+ (void)chooseForWindow:(NSWindow *)window;
@end

/// Befehle der Seiten „Claude“ und „Sicherung“, auch fuer die Menueleiste.
@interface VIMFWPane : NSObject
@property VIMMachine *machine;
- (instancetype)initWithWindow:(NSWindow *)window commit:(BOOL (^)(NSDictionary *settings))commit refresh:(void (^)(void))refresh;
/// Zeile mit der Zahl der Rechte ohne Rueckfrage, oder nil.
- (nullable NSString *)rightsSummary;
/// Name und Wert der gesetzten Kennungen, dazu immer Hersteller, Modell und Seriennummer.
- (NSArray<NSArray<NSString *> *> *)identitySummary:(NSDictionary *)configuration;
- (void)editRights:(nullable id)sender;
- (void)copyMCP:(nullable id)sender;
- (void)export:(nullable id)sender;
- (void)showProtocol:(nullable id)sender;
- (void)editIdentity:(nullable id)sender;
@end
/// Rechte fuer Claude ohne Rueckfrage. Dieselbe Datei liest der MCP-Server vor jeder Aktion. Nicht im VM-Paket, damit ein Export keine Rechte mitbringt.
@interface VIMFWRights : NSObject
@property(class, readonly) NSArray<NSArray<NSString *> *> *all;
@property(class, readonly) NSURL *file;
@property(class, readonly) NSDictionary *stored;
+ (NSArray<NSString *> *)kindsForMachine:(nullable NSString *)identifier;
+ (BOOL)setKinds:(NSArray *)kinds forMachine:(NSString *)identifier error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
