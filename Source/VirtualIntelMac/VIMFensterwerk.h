// Fensterwerk (PJ Labs): zusaetzliche VM-Einstellungen, Austausch mit Windows,
// Aenderungsprotokoll, Export und MCP-Freigabe. Alles liegt im VM-Paket.
#import <Cocoa/Cocoa.h>
@class VIMMachine;
NS_ASSUME_NONNULL_BEGIN
/// "1920x1200" -> Breite/Hoehe; NSZeroSize bei leer oder ungueltig.
NSSize VIMFWResolution(id _Nullable value);
/// NVMe-Seriennummer aus der eigenen Kennung der VM (hoechstens 20 Zeichen).
NSString *VIMFWDiskSerial(NSDictionary *configuration);
/// Die von Fensterwerk ergaenzten Einstellungen mit Vorgaben, fuer Anzeige und MCP.
NSDictionary *VIMFWSummary(NSDictionary *configuration);
/// Einstellungen, die ueber die lokale Schnittstelle (MCP) geaendert werden duerfen.
NSSet<NSString *> *VIMFWRemoteKeys(void);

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

@interface VIMFWPane : NSObject
+ (NSView *)viewForMachine:(VIMMachine *)machine values:(NSDictionary *)values running:(BOOL)running
                    window:(NSWindow *)window commit:(BOOL (^)(NSDictionary *settings))commit refresh:(void (^)(void))refresh;
@end
NS_ASSUME_NONNULL_END
