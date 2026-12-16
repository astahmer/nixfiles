#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>

@interface NearfieldApp : NSObject <NSApplicationDelegate>
@property(strong) NSStatusItem *statusItem;
@property(strong) NSMenuItem *state;
@property(strong) NSTask *engine;
@end

@implementation NearfieldApp
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.title = @"NF";
    NSMenu *menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    self.state = [menu addItemWithTitle:@"Starting Nearfield…" action:nil keyEquivalent:@""];
    self.state.enabled = NO;
    NSMenuItem *start = [menu addItemWithTitle:@"Start" action:@selector(start:) keyEquivalent:@""];
    start.target = self;
    NSMenuItem *stop = [menu addItemWithTitle:@"Pause microphone" action:@selector(stop:) keyEquivalent:@""];
    stop.target = self;
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [menu addItemWithTitle:@"Quit Nearfield" action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target = NSApp;
    self.statusItem.menu = menu;
    [self start:nil];
}

- (void)start:(id)sender {
    if (self.engine) return;
    self.state.title = @"Waiting for microphone permission";
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!granted) {
                self.state.title = @"Allow Nearfield in Privacy & Security → Microphone";
                return;
            }
            if (self.engine) return;
            NSURL *path = [[NSBundle mainBundle] URLForResource:@"engine-path" withExtension:@"txt"];
            NSString *enginePath = [NSString stringWithContentsOfURL:path encoding:NSUTF8StringEncoding error:nil];
            if (enginePath.length == 0) {
                self.state.title = @"Missing Nearfield engine";
                return;
            }

            NSTask *task = [[NSTask alloc] init];
            task.executableURL = [NSURL fileURLWithPath:enginePath];
            NSPipe *log = [NSPipe pipe];
            task.standardOutput = log;
            task.standardError = log;
            __weak NearfieldApp *owner = self;
            log.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
                NSData *data = handle.availableData;
                if (data.length == 0) {
                    handle.readabilityHandler = nil;
                    return;
                }
                NSString *message = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (message.length == 0) return;
                NSLog(@"%@", [message stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ([message containsString:@"Hybrid READY"]) owner.state.title = @"Inworld + Nearfield → BlackHole 2ch";
                    else if ([message containsString:@"Nearfield Fast ready"]) owner.state.title = @"Nearfield Fast → BlackHole 2ch";
                    else if ([message containsString:@"BlackHole 2ch not found"]) owner.state.title = @"Install BlackHole 2ch, then select Start";
                });
            };
            task.terminationHandler = ^(NSTask *finished) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (owner.engine != finished) return;
                    owner.engine = nil;
                    if (finished.terminationStatus == 2) owner.state.title = @"Install BlackHole 2ch, then select Start";
                    else if (finished.terminationStatus == 3) owner.state.title = @"No physical microphone available";
                    else owner.state.title = @"Stopped • select Start to retry";
                });
            };
            self.state.title = @"Starting Nearfield…";
            NSError *error = nil;
            if ([task launchAndReturnError:&error]) self.engine = task;
            else self.state.title = error.localizedDescription ?: @"Could not start Nearfield";
        });
    }];
}

- (void)stop:(id)sender {
    if (self.engine.running) [self.engine terminate];
    self.engine = nil;
    self.state.title = @"Paused";
}

- (void)applicationWillTerminate:(NSNotification *)note {
    [self stop:nil];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NearfieldApp *delegate = [NearfieldApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
