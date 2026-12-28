#import <Cocoa/Cocoa.h>
@class VIMMachine;
/// A settings editor attached to a window. Validation keeps it open, so that no
/// input is lost. The presenting controller retains it until it is dismissed.
@interface VIMConfigurationSheet : NSWindowController
@property(copy) BOOL (^save)(NSWindow *window);
@property(weak, readonly) NSButton *saveButton;
- (instancetype)initWithTitle:(NSString *)title content:(NSView *)content;
@end
@interface VIMMachineSettings : NSObject
+ (void)showForMachine:(VIMMachine *)machine window:(NSWindow *)window completion:(void (^)(void))completion;
/// Opens a page by its token (General, System, Display, Storage, Network, Sound,
/// Input, Sharing, Claude, Transfer) or by the name of a device on it.
+ (void)showForMachine:(VIMMachine *)machine page:(NSString *)page window:(NSWindow *)window;
+ (void)requestMicrophoneAccessFromWindow:(NSWindow *)window;
/// Development harness: render only this app's own configuration content.
+ (BOOL)captureForMachine:(VIMMachine *)machine toURL:(NSURL *)URL error:(NSError **)error;
/// Writes one PNG per page and appearance, named Page-Light.png and Page-Dark.png.
+ (void)capturePagesForMachine:(VIMMachine *)machine toDirectory:(NSURL *)directory completion:(void (^)(NSError *error))completion;
+ (void)checkPaneCyclingForMachine:(VIMMachine *)machine completion:(void (^)(BOOL passed))completion;
@end
