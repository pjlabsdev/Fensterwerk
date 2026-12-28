#import <Cocoa/Cocoa.h>
@class VIMMachine;
@interface VIMLibraryViewController : NSViewController <NSMenuItemValidation>
@property(nonatomic, readonly) VIMMachine *selectedMachine;
@property(readonly) NSArray<VIMMachine *> *machines;
@property(nonatomic, readonly) BOOL compact;
@property(nonatomic, readonly) NSString *arrangement;
- (void)reloadLibrary;
- (void)showLibrary;
- (void)openExistingMac:(id)sender;
- (void)importWindowsDisk:(id)sender;
- (void)registerPackageURL:(NSURL *)URL;
- (void)setDensityFromMenu:(NSMenuItem *)sender;
- (void)arrangeFromMenu:(NSMenuItem *)sender;
- (void)removeSelectedMachine:(id)sender;
- (void)startMachine:(id)sender;
- (void)togglePauseSelectedMachine:(id)sender;
- (void)machineSettings:(id)sender;
- (IBAction)showSelectedPerformanceMonitor:(id)sender;
@end
