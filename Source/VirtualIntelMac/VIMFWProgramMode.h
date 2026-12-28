// Fensterwerk (PJ Labs): "Nur Windows-Programme". Jedes Windows-Fenster wird ein eigenes Mac-Fenster mit dem passenden Ausschnitt des VM-Bildes.
#import <Cocoa/Cocoa.h>
@class VIMMachine, VIMMetalView, VIMQMPConnection;
NS_ASSUME_NONNULL_BEGIN
/// Einstellung je VM: beim Start gleich nur die Programme zeigen.
extern NSString *const VIMFWProgramWindowsKey;
/// Dateiendung des Startauftrags in den gesicherten Mac-Programmen.
extern NSString *const VIMFWProgramLaunchExtension;
/// Windows 10 und 11.
BOOL VIMFWSupportsPrograms(VIMMachine *machine);

@interface VIMFWProgramMode : NSObject
/// Programmfenster sind zu sehen oder warten auf Windows.
@property(nonatomic, readonly) BOOL active;
/// Groesse des Windows-Schirms in Mac-Punkten, solange Programmfenster gezeigt werden, sonst NSZeroSize.
@property(nonatomic, readonly) NSSize screenSize;
@property(nonatomic, readonly) NSArray<NSDictionary *> *programs;
/// Aufloesung und Arbeitsbereich haben sich geaendert.
@property(nonatomic, copy) void (^screenChanged)(void);
/// Befehle der VM fuer das Symbol in der Menueleiste, eine VIMSession.
@property(nonatomic, weak) NSWindowController *controller;
- (instancetype)initWithMachine:(VIMMachine *)machine view:(VIMMetalView *)view directory:(NSString *)directory agent:(NSString *)agent log:(nullable NSFileHandle *)log;
/// Die VM haengt am gemeinsamen Netz von QEMU, der Helfer meldet sich ueber eine Adresse, die es nur dort gibt. Sonst braucht Windows den Treiber fuer den seriellen VirtIO-Anschluss.
@property(nonatomic) BOOL direct;
/// Desktop einer VM, die ohne Grafiktreiber gleich mit dem hoeheren Schirm startet, sonst NSZeroSize. Der Streifen darueber bleibt dauerhaft verborgen.
@property(nonatomic) NSSize fixedDesktop;
/// Argumente fuer QEMU. Ohne direct starten nur VMs mit dem Anschluss, in denen die Ansicht schon einmal gewaehlt war.
- (NSArray<NSString *> *)arguments;
/// Zusatz fuer das Netz der VM (-netdev user), leer ohne direct.
- (NSString *)networkOption;
/// Nach dem Start von QEMU.
- (void)startWithControl:(VIMQMPConnection *)control;
/// Wechselt zwischen Programmfenstern und Desktop. Richtet Windows beim ersten Mal nach Rueckfrage ein.
- (void)show;
- (void)showDesktop;
/// Einzelne Fenster sind abgekoppelt, der Windows-Desktop bleibt im VM-Fenster.
@property(nonatomic, readonly) BOOL split;
/// Verborgene Zeilen ueber dem Desktop dieser Groesse, 0 ohne abgekoppelte Fenster. Fragt die Sitzung beim Setzen der Aufloesung.
- (NSInteger)hiddenRowsForDesktop:(NSSize)pixels;
/// Holt alle abgekoppelten Fenster zurueck.
- (void)endSplit;
/// Untermenue mit den offenen Windows-Fenstern. Ein Haken heisst abgekoppelt. nil, solange nur Programme gezeigt werden.
- (nullable NSMenu *)detachMenu;
- (void)runProgram:(NSString *)identifier;
- (void)stop;
/// Untermenue mit den Programmen aus dem Startmenue. save: als Mac-Programm sichern statt oeffnen.
- (NSMenu *)programMenuForSaving:(BOOL)save;
@end
NS_ASSUME_NONNULL_END
