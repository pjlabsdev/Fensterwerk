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

/// Ordner, Zwischenablage und abgelegte Dateien. Der eigene Helfer in Windows (pjaustausch) erreicht freigabe.py ueber eine Adresse, die es nur im Netz der VM gibt.
@interface VIMFWExchange : NSObject
/// Windows ab 7. Aelteres Windows tauscht nur ueber VMware Tools aus.
+ (BOOL)supportsGuest:(nullable NSString *)guest;
/// Grund, warum der Austausch nicht starten kann, oder nil.
+ (nullable NSString *)problemForConfiguration:(NSDictionary *)configuration;
/// direct: Die VM haengt am gemeinsamen Netz von QEMU. In anderen Netzen bleibt nur ein vorhandener SPICE-WebDAV-Dienst in Windows.
- (instancetype)initWithDirectory:(NSString *)directory direct:(BOOL)direct;
- (NSArray<NSString *> *)arguments;
/// Zusatz fuer das Netz der VM (-netdev user), leer ohne direct.
- (NSString *)networkOption;
- (void)startWithLog:(nullable NSFileHandle *)log;
/// Gilt sofort, auch in der laufenden VM. clipboard: NO, solange VMware Tools die Zwischenablage abgleichen.
- (void)updateConfiguration:(NSDictionary *)configuration clipboard:(BOOL)clipboard;
/// Fassung des Helfers in Windows, 0 solange er sich nicht meldet.
@property(nonatomic, readonly) NSInteger helper;
@property(nonatomic, copy, nullable) void (^helperChanged)(void);
/// Schickt Dateien nach Windows. Die Stelle gilt in Pixeln des Windows-Schirms.
- (BOOL)dropFiles:(NSArray<NSURL *> *)files at:(CGPoint)point;
- (void)stop;
@end

/// Richtet Windows einmal ein: ueber den Gast-Agenten, sonst mit einer CD.
@interface VIMFWSetup : NSObject
/// YES: Der Gast-Agent antwortet und jemand ist in Windows angemeldet.
+ (void)probe:(NSString *)agent completion:(void (^)(BOOL ready))completion;
/// Installiert die Helfer. ask: vorher fragen. Fehler zeigt die Methode selbst. done: NO bei Abbruch oder Fehler.
+ (void)installForMachine:(VIMMachine *)machine agent:(NSString *)agent window:(nullable NSWindow *)window ask:(BOOL)ask completion:(void (^)(BOOL done))completion;
/// Bietet die CD zum Einrichten an, fuer ein Windows ohne Gast-Agenten.
+ (void)offerDiscForMachine:(VIMMachine *)machine window:(nullable NSWindow *)window;
/// Probiert erst den Gast-Agenten, dann die CD.
+ (void)runForMachine:(VIMMachine *)machine agent:(NSString *)agent window:(nullable NSWindow *)window completion:(nullable void (^)(BOOL done))completion;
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
