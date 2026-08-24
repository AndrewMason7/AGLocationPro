//
//  AGLocationPro — Tweak.x
//  Antigravity Location Spoofing Engine (v3.0 — Elite Production)
//
//  Architecture
//  ────────────
//  0. AGLogger             — Persistent file logger (Documents/AGLocationPro/debug.log).
//  1. AGLocationManager    — Singleton. Thread-safe prefs, jitter, coordinate validation, runtime counters.
//  2. AGPresetLocation     — Value-object for quick-pick cities.
//  3. AGMapViewController  — Full MKMapView picker with search + pin-drop + geocoding.
//  4. AGStatusDot          — Floating indicator (green/orange/red) in the corner.
//  5. CLLocationManager hooks — The Engine (Heartbeat + Jitter + Exception Safety + Instrumentation).
//  6. UIWindow hook       — The Trigger (2-finger long-press, 1.0 s).
//

#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>
#import <MapKit/MapKit.h>
#import <objc/runtime.h>

// ─── Constants ───────────────────────────────────────────────────────────────

static NSString *const kAGTweakName        = @"AGLocationPro";
static NSString *const kAGPrefsFilename    = @"AGLocationPro.plist";
static NSString *const kAGKeyEnabled       = @"enabled";
static NSString *const kAGKeyLatitude      = @"latitude";
static NSString *const kAGKeyLongitude     = @"longitude";
static NSString *const kAGKeyLocationName  = @"locationName";
static NSString *const kAGKeyShowStatusDot  = @"showStatusDot";
static NSString *const kAGGestureTagKey    = @"ag_gestureAttached";

static NSString *const kAGLogDirName       = @"AGLocationPro";
static NSString *const kAGLogFileName      = @"debug.log";
static const NSUInteger kAGLogMaxSize      = 512 * 1024; // 512 KB max before rotation
static const NSUInteger kAGLogMaxArchives  = 3;          // Keep 3 old logs

// Single static key for associated objects to avoid collision
static const char *kAGTimerKey = "kAGTimerKey";

#define AGLog(fmt, ...) do { \
    NSString *_msg = [NSString stringWithFormat:@"" fmt, ##__VA_ARGS__]; \
    NSLog(@"[AGLocationPro] %@", _msg); \
    [AGLogger log:@"INFO" message:_msg]; \
} while(0)

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 0. AGLogger (Persistent File Logger)
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

@interface AGLogger : NSObject
+ (void)log:(NSString *)level message:(NSString *)message;
+ (void)logEvent:(NSString *)event details:(NSString *)details;
+ (NSString *)logFilePath;
+ (NSString *)logDirPath;
+ (NSString *)readLog;
+ (void)clearLog;
+ (void)rotateIfNeeded;
@end

@implementation AGLogger

+ (NSString *)logDirPath {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    return [docs stringByAppendingPathComponent:kAGLogDirName];
}

+ (NSString *)logFilePath {
    return [[self logDirPath] stringByAppendingPathComponent:kAGLogFileName];
}

+ (void)_ensureLogDir {
    NSString *dir = [self logDirPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
}

+ (NSString *)_timestamp {
    static NSDateFormatter *fmt = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
        fmt.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return [fmt stringFromDate:[NSDate date]];
}

+ (void)rotateIfNeeded {
    NSString *path = [self logFilePath];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *attr = [fm attributesOfItemAtPath:path error:nil];
    if (!attr) return;
    
    unsigned long long size = [attr fileSize];
    if (size < kAGLogMaxSize) return;
    
    NSString *dir = [self logDirPath];
    // Rotate: debug.3.log -> delete, debug.2.log -> debug.3.log, etc.
    for (NSInteger i = (NSInteger)kAGLogMaxArchives; i >= 1; i--) {
        NSString *src = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"debug.%ld.log", (long)i]];
        NSString *dst = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"debug.%ld.log", (long)(i + 1)]];
        if (i == (NSInteger)kAGLogMaxArchives) {
            [fm removeItemAtPath:src error:nil];
        } else {
            [fm moveItemAtPath:src toPath:dst error:nil];
        }
    }
    NSString *archive1 = [dir stringByAppendingPathComponent:@"debug.1.log"];
    [fm moveItemAtPath:path toPath:archive1 error:nil];
}

+ (void)log:(NSString *)level message:(NSString *)message {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        [self _ensureLogDir];
        [self rotateIfNeeded];
        
        NSString *entry = [NSString stringWithFormat:@"[%@] [%@] %@\n", [self _timestamp], level, message];
        NSString *path = [self logFilePath];
        NSFileManager *fm = [NSFileManager defaultManager];
        
        if (![fm fileExistsAtPath:path]) {
            // Write header
            NSString *header = [NSString stringWithFormat:
                @"════════════════════════════════════════════════════\n"
                 "  AGLocationPro Debug Log\n"
                 "  Session Started: %@\n"
                 "  App: %@\n"
                 "════════════════════════════════════════════════════\n\n",
                [self _timestamp],
                [[NSBundle mainBundle] bundleIdentifier] ?: @"Unknown"];
            [header writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        [fh seekToEndOfFile];
        [fh writeData:[entry dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    });
}

+ (void)logEvent:(NSString *)event details:(NSString *)details {
    NSString *msg = [NSString stringWithFormat:@"⚡ %@ | %@", event, details];
    [self log:@"EVENT" message:msg];
}

+ (NSString *)readLog {
    NSString *path = [self logFilePath];
    NSString *contents = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!contents || contents.length == 0) return @"(No logs yet)";
    
    // Return last 100 lines to avoid memory issues
    NSArray *lines = [contents componentsSeparatedByString:@"\n"];
    if (lines.count > 100) {
        NSArray *tail = [lines subarrayWithRange:NSMakeRange(lines.count - 100, 100)];
        return [NSString stringWithFormat:@"... (showing last 100 of %lu lines)\n%@", (unsigned long)lines.count, [tail componentsJoinedByString:@"\n"]];
    }
    return contents;
}

+ (void)clearLog {
    [[NSFileManager defaultManager] removeItemAtPath:[self logFilePath] error:nil];
}

@end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 1. AGLocationManager (Singleton)
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

@interface AGLocationManager : NSObject
@property (nonatomic, assign) BOOL      enabled;
@property (nonatomic, assign) double    latitude;
@property (nonatomic, assign) double    longitude;
@property (nonatomic, copy)   NSString *locationName;
@property (nonatomic, assign) BOOL      showStatusDot;

// ─── Runtime Instrumentation ─────────────────────────────────────────────
@property (nonatomic, assign) NSUInteger hookCountSpoofed;       // Times fake location was delivered
@property (nonatomic, assign) NSUInteger hookCountPassthrough;   // Times %orig was called instead
@property (nonatomic, assign) NSUInteger hookCountErrors;        // Exceptions caught in delegate callbacks
@property (nonatomic, assign) NSUInteger hookCountRequestLoc;    // requestLocation spoof count
@property (nonatomic, assign) NSUInteger hookCountPropertyRead;  // .location property spoof count
@property (nonatomic, strong) NSDate    *sessionStart;           // When spoofing was enabled this session
@property (nonatomic, strong) NSDate    *lastSpoofedAt;          // Timestamp of last successful spoof

+ (instancetype)shared;
- (void)loadSettings;
- (BOOL)saveSettings;
- (CLLocation *)fakeLocation;
- (BOOL)hasValidCoordinates;
- (void)resetCounters;
- (NSString *)statusSummary;
+ (BOOL)isValidLatitude:(double)lat longitude:(double)lon;
@end

@implementation AGLocationManager

+ (instancetype)shared {
    static AGLocationManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
        instance.sessionStart = [NSDate date];
        [instance loadSettings];
    });
    return instance;
}

- (NSString *)_prefsPath {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    if (!docs) {
        AGLog(@"WARN: Documents directory unavailable, falling back to tmp.");
        docs = NSTemporaryDirectory();
    }
    return [docs stringByAppendingPathComponent:kAGPrefsFilename];
}

- (void)loadSettings {
    @synchronized (self) {
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:[self _prefsPath]];
        if (!prefs) {
            self.enabled      = NO;
            self.latitude     = 0.0;
            self.longitude    = 0.0;
            self.locationName = @"Not Set";
            self.showStatusDot = YES;
            return;
        }
        self.enabled      = [prefs[kAGKeyEnabled] boolValue];
        self.latitude     = [prefs[kAGKeyLatitude] doubleValue];
        self.longitude    = [prefs[kAGKeyLongitude] doubleValue];
        self.locationName = prefs[kAGKeyLocationName] ?: @"Custom";
        self.showStatusDot = prefs[kAGKeyShowStatusDot] ? [prefs[kAGKeyShowStatusDot] boolValue] : YES;
    }
}

- (BOOL)saveSettings {
    @synchronized (self) {
        NSDictionary *prefs = @{
            kAGKeyEnabled       : @(self.enabled),
            kAGKeyLatitude      : @(self.latitude),
            kAGKeyLongitude     : @(self.longitude),
            kAGKeyLocationName  : self.locationName ?: @"Custom",
            kAGKeyShowStatusDot : @(self.showStatusDot)
        };
        BOOL ok = [prefs writeToFile:[self _prefsPath] atomically:YES];
        [AGLogger logEvent:@"SETTINGS_SAVED" details:[NSString stringWithFormat:
            @"enabled=%@ lat=%.6f lon=%.6f name=%@ saved=%@",
            self.enabled ? @"YES" : @"NO", self.latitude, self.longitude,
            self.locationName ?: @"?", ok ? @"OK" : @"FAIL"]];
        return ok;
    }
}

- (CLLocation *)fakeLocation {
    if (![self hasValidCoordinates]) return nil;
    
    // Add ±0.000005 jitter (approx 0.5m) to prevent static coordinate detection
    double latDrift = ((double)arc4random() / 0xFFFFFFFF) * 0.00001 - 0.000005;
    double lonDrift = ((double)arc4random() / 0xFFFFFFFF) * 0.00001 - 0.000005;

    return [[CLLocation alloc] initWithCoordinate:CLLocationCoordinate2DMake(self.latitude + latDrift, self.longitude + lonDrift)
                                         altitude:15.0 + (arc4random_uniform(5))
                                horizontalAccuracy:5.0
                                  verticalAccuracy:5.0
                                         timestamp:[NSDate date]];
}

- (BOOL)hasValidCoordinates {
    return [AGLocationManager isValidLatitude:self.latitude longitude:self.longitude]
        && !(self.latitude == 0.0 && self.longitude == 0.0);
}

+ (BOOL)isValidLatitude:(double)lat longitude:(double)lon {
    return (lat >= -90.0 && lat <= 90.0 && lon >= -180.0 && lon <= 180.0);
}

- (void)resetCounters {
    self.hookCountSpoofed     = 0;
    self.hookCountPassthrough = 0;
    self.hookCountErrors      = 0;
    self.hookCountRequestLoc  = 0;
    self.hookCountPropertyRead = 0;
    self.sessionStart         = [NSDate date];
    self.lastSpoofedAt        = nil;
    [AGLogger logEvent:@"COUNTERS_RESET" details:@"All runtime counters zeroed"];
}

- (NSString *)statusSummary {
    NSTimeInterval uptime = [[NSDate date] timeIntervalSinceDate:self.sessionStart ?: [NSDate date]];
    NSInteger mins = (NSInteger)(uptime / 60);
    NSInteger secs = (NSInteger)uptime % 60;
    
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"Session: %ldm %lds\n", (long)mins, (long)secs];
    [s appendFormat:@"\n📊 Hook Statistics:\n"];
    [s appendFormat:@"  ✅ Updates Spoofed:  %lu\n", (unsigned long)self.hookCountSpoofed];
    [s appendFormat:@"  🔁 Requests Spoofed: %lu\n", (unsigned long)self.hookCountRequestLoc];
    [s appendFormat:@"  📖 Property Reads:   %lu\n", (unsigned long)self.hookCountPropertyRead];
    [s appendFormat:@"  ⏩ Passthrough:      %lu\n", (unsigned long)self.hookCountPassthrough];
    [s appendFormat:@"  ❌ Errors:           %lu\n", (unsigned long)self.hookCountErrors];
    
    NSUInteger total = self.hookCountSpoofed + self.hookCountPassthrough;
    if (total > 0) {
        double pct = (double)self.hookCountSpoofed / (double)total * 100.0;
        [s appendFormat:@"\n🎯 Intercept Rate: %.1f%%\n", pct];
    }
    
    if (self.lastSpoofedAt) {
        NSTimeInterval ago = [[NSDate date] timeIntervalSinceDate:self.lastSpoofedAt];
        [s appendFormat:@"⏱️ Last Spoof: %.0fs ago\n", ago];
    } else {
        [s appendString:@"⏱️ Last Spoof: Never\n"];
    }
    
    if (self.enabled && [self hasValidCoordinates]) {
        [s appendFormat:@"\n📍 Target: %@\n   %.6f, %.6f", self.locationName, self.latitude, self.longitude];
    }
    
    return [s copy];
}

@end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 2. AGPresetLocation
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

@interface AGPresetLocation : NSObject
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, assign) double    latitude;
@property (nonatomic, assign) double    longitude;
+ (instancetype)name:(NSString *)n lat:(double)la lon:(double)lo;
+ (NSArray<AGPresetLocation *> *)all;
@end

@implementation AGPresetLocation
+ (instancetype)name:(NSString *)n lat:(double)la lon:(double)lo {
    AGPresetLocation *p = [[self alloc] init];
    p.name = n; p.latitude = la; p.longitude = lo;
    return p;
}
+ (NSArray<AGPresetLocation *> *)all {
    return @[
        [self name:@"🗼 Paris, France"       lat:48.8566   lon:2.3522],
        [self name:@"🗽 New York, USA"       lat:40.7128   lon:-74.0060],
        [self name:@"🏯 Tokyo, Japan"        lat:35.6762   lon:139.6503],
        [self name:@"🎡 London, UK"          lat:51.5074   lon:-0.1278],
        [self name:@"🏙️ Dubai, UAE"          lat:25.2048   lon:55.2708],
        [self name:@"🌉 San Francisco, USA"  lat:37.7749   lon:-122.4194],
        [self name:@"🗿 Sydney, Australia"   lat:-33.8688  lon:151.2093],
        [self name:@"🌸 Seoul, South Korea"  lat:37.5665   lon:126.9780],
        [self name:@"🏔️ Zurich, Switzerland" lat:47.3769   lon:8.5417],
        [self name:@"🏖️ Cancún, Mexico"      lat:21.1619   lon:-86.8515],
    ];
}
@end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 3. AGMapViewController
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

@interface AGMapViewController : UIViewController <MKMapViewDelegate, UISearchBarDelegate>
@property (nonatomic, strong) MKMapView       *mapView;
@property (nonatomic, strong) UISearchBar     *searchBar;
@property (nonatomic, strong) UILabel         *coordLabel;
@property (nonatomic, strong) UIButton        *confirmButton;
@property (nonatomic, strong) MKPointAnnotation *pin;
@property (nonatomic, assign) CLLocationCoordinate2D selectedCoord;
@property (nonatomic, copy)   NSString        *selectedName;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation AGMapViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = @"AGLocationPro — Map";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_cancel)];

    self.searchBar = [[UISearchBar alloc] init];
    self.searchBar.placeholder = @"Search location…";
    self.searchBar.delegate = self;
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.searchBar];

    self.mapView = [[MKMapView alloc] init];
    self.mapView.delegate = self;
    self.mapView.showsUserLocation = NO;
    self.mapView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.mapView];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_handleMapTap:)];
    [self.mapView addGestureRecognizer:tap];

    self.coordLabel = [[UILabel alloc] init];
    self.coordLabel.text = @"Tap the map to set location";
    self.coordLabel.textAlignment = NSTextAlignmentCenter;
    self.coordLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightMedium];
    self.coordLabel.textColor = [UIColor secondaryLabelColor];
    self.coordLabel.numberOfLines = 2;
    self.coordLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.coordLabel];

    self.confirmButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.confirmButton setTitle:@"✅ Confirm Location" forState:UIControlStateNormal];
    self.confirmButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.confirmButton.backgroundColor = [UIColor systemGreenColor];
    [self.confirmButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.confirmButton.layer.cornerRadius = 12;
    self.confirmButton.enabled = NO;
    self.confirmButton.alpha = 0.5;
    [self.confirmButton addTarget:self action:@selector(_confirm) forControlEvents:UIControlEventTouchUpInside];
    self.confirmButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.confirmButton];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.spinner];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.searchBar.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.searchBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.searchBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],

        [self.mapView.topAnchor constraintEqualToAnchor:self.searchBar.bottomAnchor],
        [self.mapView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.mapView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.mapView.bottomAnchor constraintEqualToAnchor:self.coordLabel.topAnchor constant:-8],

        [self.coordLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.coordLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],

        [self.confirmButton.topAnchor constraintEqualToAnchor:self.coordLabel.bottomAnchor constant:10],
        [self.confirmButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
        [self.confirmButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
        [self.confirmButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [self.confirmButton.heightAnchor constraintEqualToConstant:50],

        [self.spinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.mapView.centerYAnchor],
    ]];

    AGLocationManager *mgr = [AGLocationManager shared];
    if ([mgr hasValidCoordinates]) {
        CLLocationCoordinate2D saved = CLLocationCoordinate2DMake(mgr.latitude, mgr.longitude);
        [self _dropPinAt:saved withName:mgr.locationName ?: @"Saved Location"];
        MKCoordinateRegion region = MKCoordinateRegionMakeWithDistance(saved, 5000, 5000);
        [self.mapView setRegion:region animated:NO];
    }
}

- (void)_dropPinAt:(CLLocationCoordinate2D)coord withName:(NSString *)name {
    @try {
        if (self.pin) [self.mapView removeAnnotation:self.pin];
        self.pin = [[MKPointAnnotation alloc] init];
        self.pin.coordinate = coord;
        self.pin.title = name ?: @"Selected";
        [self.mapView addAnnotation:self.pin];
        self.selectedCoord = coord;
        self.selectedName  = name ?: @"Custom";
        self.coordLabel.text = [NSString stringWithFormat:@"📍 %@\n%.6f, %.6f", self.selectedName, coord.latitude, coord.longitude];
        self.confirmButton.enabled = YES;
        self.confirmButton.alpha   = 1.0;
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"_dropPinAt crashed: %@", e]];
    }
}

- (void)_handleMapTap:(UITapGestureRecognizer *)gesture {
    @try {
        CGPoint point = [gesture locationInView:self.mapView];
        CLLocationCoordinate2D coord = [self.mapView convertPoint:point toCoordinateFromView:self.mapView];
        if (![AGLocationManager isValidLatitude:coord.latitude longitude:coord.longitude]) return;

        [self _dropPinAt:coord withName:@"Locating..."];
        [self.spinner startAnimating];

        CLGeocoder *geocoder = [[CLGeocoder alloc] init];
        CLLocation *loc = [[CLLocation alloc] initWithLatitude:coord.latitude longitude:coord.longitude];
        __weak typeof(self) weakSelf = self;
        [geocoder reverseGeocodeLocation:loc completionHandler:^(NSArray<CLPlacemark *> *placemarks, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                @try {
                    [strongSelf.spinner stopAnimating];
                    if (!error && placemarks.count > 0) {
                        CLPlacemark *pm = placemarks.firstObject;
                        NSString *friendly = pm.locality ?: pm.name ?: pm.country ?: @"Unknown";
                        strongSelf.pin.title = friendly;
                        strongSelf.selectedName = friendly;
                        strongSelf.coordLabel.text = [NSString stringWithFormat:@"📍 %@\n%.6f, %.6f", friendly, coord.latitude, coord.longitude];
                    } else {
                        strongSelf.pin.title = @"Custom Pin";
                    }
                } @catch (NSException *e) {
                    [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Geocode completion crashed: %@", e]];
                }
            });
        }];
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"_handleMapTap crashed: %@", e]];
    }
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    NSString *query = searchBar.text;
    if (!query.length) return;

    [self.spinner startAnimating];
    MKLocalSearchRequest *request = [[MKLocalSearchRequest alloc] init];
    request.naturalLanguageQuery = query;
    MKLocalSearch *search = [[MKLocalSearch alloc] initWithRequest:request];
    [search startWithCompletionHandler:^(MKLocalSearchResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            if (!error && response.mapItems.count > 0) {
                MKMapItem *item = response.mapItems.firstObject;
                [self _dropPinAt:item.placemark.coordinate withName:item.name ?: @"Search Result"];
                MKCoordinateRegion region = MKCoordinateRegionMakeWithDistance(item.placemark.coordinate, 5000, 5000);
                [self.mapView setRegion:region animated:YES];
            }
        });
    }];
}

- (void)_confirm {
    @try {
        AGLocationManager *mgr = [AGLocationManager shared];
        mgr.latitude     = self.selectedCoord.latitude;
        mgr.longitude    = self.selectedCoord.longitude;
        mgr.locationName = self.selectedName;
        mgr.enabled      = YES;
        [mgr saveSettings];
        [self dismissViewControllerAnimated:YES completion:^{
            @try { [AGMapViewController _showStatusToast]; }
            @catch (NSException *e) { [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Toast after confirm crashed: %@", e]]; }
        }];
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"_confirm crashed: %@", e]];
    }
}

- (void)_cancel {
    @try { [self dismissViewControllerAnimated:YES completion:nil]; }
    @catch (NSException *e) { [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"_cancel crashed: %@", e]]; }
}

+ (void)_showStatusToast {
    dispatch_async(dispatch_get_main_queue(), ^{
        AGLocationManager *mgr = [AGLocationManager shared];
        NSString *msg;
        if (mgr.enabled) {
            NSUInteger total = mgr.hookCountSpoofed + mgr.hookCountRequestLoc + mgr.hookCountPropertyRead;
            if (total > 0) {
                msg = [NSString stringWithFormat:
                    @"✅ Spoofing CONFIRMED Active\n"
                     "📍 %@\n%.4f, %.4f\n\n"
                     "📊 Intercepted: %lu updates",
                    mgr.locationName, mgr.latitude, mgr.longitude,
                    (unsigned long)total];
                if (mgr.hookCountErrors > 0) {
                    msg = [msg stringByAppendingFormat:@"\n⚠️ %lu errors caught", (unsigned long)mgr.hookCountErrors];
                }
            } else {
                msg = [NSString stringWithFormat:
                    @"🟡 Spoofing Enabled (Waiting)\n"
                     "📍 %@\n%.4f, %.4f\n\n"
                     "No location requests intercepted yet.\n"
                     "The app hasn't asked for location.",
                    mgr.locationName, mgr.latitude, mgr.longitude];
            }
        } else {
            msg = @"🔴 Spoofing is OFF.\nReal location will be used.";
        }
        UIAlertController *toast = [UIAlertController alertControllerWithTitle:kAGTweakName message:msg preferredStyle:UIAlertControllerStyleAlert];
        [toast addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [AGMapViewController _safePresent:toast];
    });
}

+ (UIViewController *)_topViewController {
    @try {
        UIViewController *root = nil;
        // iOS 13+ scene-based window discovery
        if (@available(iOS 13.0, *)) {
            for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
                if (scene.activationState == UISceneActivationStateForegroundActive && [scene isKindOfClass:[UIWindowScene class]]) {
                    UIWindowScene *ws = (UIWindowScene *)scene;
                    for (UIWindow *w in ws.windows) {
                        if (w.isKeyWindow) { root = w.rootViewController; break; }
                    }
                    if (root) break;
                }
            }
        }
        // Fallback for older iOS / edge cases
        if (!root) {
            root = [UIApplication sharedApplication].keyWindow.rootViewController;
        }
        if (!root) return nil;
        UIViewController *top = root;
        while (top.presentedViewController) top = top.presentedViewController;
        return top;
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"_topViewController crashed: %@", e]];
        return nil;
    }
}

+ (void)_safePresent:(UIViewController *)vc {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            UIViewController *top = [self _topViewController];
            if (!top) {
                [AGLogger log:@"WARN" message:@"Cannot present: no top view controller found"];
                return;
            }
            // Don't present if this VC is already presenting something
            if (top.presentedViewController && !top.presentedViewController.isBeingDismissed) {
                [AGLogger log:@"WARN" message:@"Cannot present: top VC is already presenting"];
                return;
            }
            [top presentViewController:vc animated:YES completion:nil];
        } @catch (NSException *e) {
            [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"_safePresent crashed: %@", e]];
        }
    });
}

@end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 4. AGStatusDot
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

@interface AGStatusDot : UIView
+ (void)updateForWindow:(UIWindow *)window;
@end

@implementation AGStatusDot
+ (void)updateForWindow:(UIWindow *)window {
    dispatch_async(dispatch_get_main_queue(), ^{
        static const NSInteger kDotTag = 88812;
        UIView *old = [window viewWithTag:kDotTag];
        AGLocationManager *mgr = [AGLocationManager shared];
        if (!mgr.enabled || !mgr.showStatusDot) { [old removeFromSuperview]; return; }

        UIView *dot = old ?: [[UIView alloc] initWithFrame:CGRectMake(0,0,10,10)];
        dot.tag = kDotTag;
        dot.layer.cornerRadius = 5;
        dot.alpha = 0.8;
        dot.userInteractionEnabled = NO;
        
        // Color reflects actual runtime state:
        // 🟢 Green  = spoofing AND has delivered fake locations
        // 🟡 Orange = enabled but no hooks fired yet (or invalid coords)
        // 🔴 Red    = errors detected in delegate callbacks
        UIColor *dotColor;
        if (mgr.hookCountErrors > 0) {
            dotColor = [UIColor systemRedColor];
        } else if (mgr.hookCountSpoofed > 0 && [mgr hasValidCoordinates]) {
            dotColor = [UIColor systemGreenColor];
        } else {
            dotColor = [UIColor systemOrangeColor];
        }
        dot.backgroundColor = dotColor;
        if (!old) [window addSubview:dot];

        CGFloat top = 10;
        if (@available(iOS 11.0, *)) top = MAX(top, window.safeAreaInsets.top + 5);
        dot.frame = CGRectMake(window.bounds.size.width - 20, top, 10, 10);
    });
}
@end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 5. CLLocationManager Hooks
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

%hook CLLocationManager

- (void)startUpdatingLocation {
    @try {
        AGLocationManager *mgr = [AGLocationManager shared];
        if (mgr.enabled && [mgr hasValidCoordinates]) {
            [AGLogger logEvent:@"HOOK_START_UPDATING" details:[NSString stringWithFormat:
                @"Intercepted startUpdatingLocation (delegate: %@)",
                NSStringFromClass([self.delegate class]) ?: @"nil"]];
            
            // Clean up previous timer to avoid overlap
            NSTimer *oldTimer = objc_getAssociatedObject(self, kAGTimerKey);
            [oldTimer invalidate];

            // Weak self for block to avoid retain cycle
            __weak CLLocationManager *weakSelf = self;
            NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
                @try {
                    CLLocationManager *strongSelf = weakSelf;
                    if (!strongSelf || ![AGLocationManager shared].enabled) {
                        [AGLogger logEvent:@"TIMER_STOPPED" details:@"Manager deallocated or spoofing disabled"];
                        [t invalidate];
                        return;
                    }
                    AGLocationManager *m = [AGLocationManager shared];
                    CLLocation *fake = [m fakeLocation];
                    if (fake && [strongSelf.delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)]) {
                        @try {
                            [strongSelf.delegate locationManager:strongSelf didUpdateLocations:@[fake]];
                            m.hookCountSpoofed++;
                            m.lastSpoofedAt = [NSDate date];
                        }
                        @catch (NSException *e) {
                            m.hookCountErrors++;
                            [AGLogger log:@"ERROR" message:[NSString stringWithFormat:
                                @"Delegate callback crashed: %@ | Reason: %@ | Delegate: %@",
                                e.name, e.reason, NSStringFromClass([strongSelf.delegate class])]];
                        }
                    } else if (!fake) {
                        [AGLogger log:@"WARN" message:@"fakeLocation returned nil during active spoofing"];
                    }
                } @catch (NSException *e) {
                    [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Timer block crashed: %@", e]];
                }
            }];
            objc_setAssociatedObject(self, kAGTimerKey, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        mgr.hookCountPassthrough++;
        [AGLogger logEvent:@"PASSTHROUGH" details:@"startUpdatingLocation → %%orig (spoofing off or invalid coords)"];
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"startUpdatingLocation hook crashed: %@ — falling through to %%orig", e]];
    }
    %orig;
}

- (void)stopUpdatingLocation {
    %orig;
    @try {
        NSTimer *timer = objc_getAssociatedObject(self, kAGTimerKey);
        if (timer) {
            [timer invalidate];
            objc_setAssociatedObject(self, kAGTimerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [AGLogger logEvent:@"HOOK_STOP_UPDATING" details:[NSString stringWithFormat:
                @"Timer invalidated (total spoofed this session: %lu)",
                (unsigned long)[AGLocationManager shared].hookCountSpoofed]];
        }
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"stopUpdatingLocation hook crashed: %@", e]];
    }
}

- (void)requestLocation {
    @try {
        AGLocationManager *mgr = [AGLocationManager shared];
        if (mgr.enabled && [mgr hasValidCoordinates]) {
            CLLocation *fake = [mgr fakeLocation];
            __weak CLLocationManager *weakSelf = self;
            if (fake && [self.delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    CLLocationManager *strongSelf = weakSelf;
                    if (!strongSelf) return;
                    @try {
                        AGLocationManager *m = [AGLocationManager shared];
                        [strongSelf.delegate locationManager:strongSelf didUpdateLocations:@[fake]];
                        m.hookCountRequestLoc++;
                        m.lastSpoofedAt = [NSDate date];
                        [AGLogger logEvent:@"HOOK_REQUEST_LOC" details:[NSString stringWithFormat:
                            @"Spoofed requestLocation → %.6f, %.6f (delegate: %@)",
                            fake.coordinate.latitude, fake.coordinate.longitude,
                            NSStringFromClass([strongSelf.delegate class])]];
                    }
                    @catch (NSException *e) {
                        [AGLocationManager shared].hookCountErrors++;
                        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:
                            @"requestLocation callback crashed: %@ | %@", e.name, e.reason]];
                    }
                });
            }
            return;
        }
        mgr.hookCountPassthrough++;
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"requestLocation hook crashed: %@ — falling through to %%orig", e]];
    }
    %orig;
}

- (CLLocation *)location {
    @try {
        AGLocationManager *mgr = [AGLocationManager shared];
        if (mgr.enabled && [mgr hasValidCoordinates]) {
            mgr.hookCountPropertyRead++;
            mgr.lastSpoofedAt = [NSDate date];
            return [mgr fakeLocation];
        }
        mgr.hookCountPassthrough++;
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"location property hook crashed: %@ — returning %%orig", e]];
    }
    return %orig;
}

%end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - 6. UIWindow Hook (The Trigger)
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

%hook UIWindow

- (void)becomeKeyWindow {
    %orig;
    @try {
        if (objc_getAssociatedObject(self, kAGGestureTagKey.UTF8String)) return;
        objc_setAssociatedObject(self, kAGGestureTagKey.UTF8String, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        UILongPressGestureRecognizer *trigger = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ag_handleTrigger:)];
        trigger.numberOfTouchesRequired = 2;
        trigger.minimumPressDuration = 1.0;
        trigger.cancelsTouchesInView = NO;
        [self addGestureRecognizer:trigger];

        [AGStatusDot updateForWindow:self];
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"becomeKeyWindow hook crashed: %@", e]];
    }
}

%new
- (void)ag_handleTrigger:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;

    @try {
        UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
        [fb prepare];
        [fb impactOccurred];

        AGLocationManager *mgr = [AGLocationManager shared];
        UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"🛰️ AGLocationPro" message:nil preferredStyle:UIAlertControllerStyleActionSheet];

        [menu addAction:[UIAlertAction actionWithTitle:@"🗺️ Pick on Map" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            @try {
                UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[AGMapViewController alloc] init]];
                nav.modalPresentationStyle = UIModalPresentationFormSheet;
                [AGMapViewController _safePresent:nav];
            } @catch (NSException *e) {
                [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Pick on Map crashed: %@", e]];
            }
        }]];

        [menu addAction:[UIAlertAction actionWithTitle:@"🌍 Quick Locations" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            @try {
                UIAlertController *presets = [UIAlertController alertControllerWithTitle:@"Quick Locations" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
                for (AGPresetLocation *p in [AGPresetLocation all]) {
                    [presets addAction:[UIAlertAction actionWithTitle:p.name style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                        @try {
                            mgr.latitude = p.latitude; mgr.longitude = p.longitude; mgr.locationName = p.name; mgr.enabled = YES;
                            [mgr saveSettings]; [AGStatusDot updateForWindow:(UIWindow *)gesture.view]; [AGMapViewController _showStatusToast];
                        } @catch (NSException *e) {
                            [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Quick location select crashed: %@", e]];
                        }
                    }]];
                }
                [presets addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
                [AGMapViewController _safePresent:presets];
            } @catch (NSException *e) {
                [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Quick Locations menu crashed: %@", e]];
            }
        }]];

        [menu addAction:[UIAlertAction actionWithTitle:@"⌨️ Enter Coordinates" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            @try {
                UIAlertController *input = [UIAlertController alertControllerWithTitle:@"Coordinates" message:@"Lat, Lon" preferredStyle:UIAlertControllerStyleAlert];
                [input addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                    tf.placeholder = @"48.8566, 2.3522";
                    tf.keyboardType = UIKeyboardTypeDecimalPad;
                    if ([mgr hasValidCoordinates]) tf.text = [NSString stringWithFormat:@"%.6f, %.6f", mgr.latitude, mgr.longitude];
                }];
                [input addAction:[UIAlertAction actionWithTitle:@"Set" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                    @try {
                        NSArray *parts = [input.textFields.firstObject.text componentsSeparatedByString:@","];
                        if (parts.count == 2) {
                            double la = [parts[0] doubleValue], lo = [parts[1] doubleValue];
                            if ([AGLocationManager isValidLatitude:la longitude:lo]) {
                                mgr.latitude = la; mgr.longitude = lo; mgr.locationName = @"Manual"; mgr.enabled = YES;
                                [mgr saveSettings]; [AGStatusDot updateForWindow:(UIWindow *)gesture.view]; [AGMapViewController _showStatusToast];
                                return;
                            }
                        }
                        UINotificationFeedbackGenerator *fail = [[UINotificationFeedbackGenerator alloc] init];
                        [fail notificationOccurred:UINotificationFeedbackTypeError];
                    } @catch (NSException *e) {
                        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Coordinate parsing crashed: %@", e]];
                    }
                }]];
                [input addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
                [AGMapViewController _safePresent:input];
            } @catch (NSException *e) {
                [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Enter Coordinates crashed: %@", e]];
            }
        }]];

        [menu addAction:[UIAlertAction actionWithTitle:mgr.enabled ? @"🔴 Disable" : @"🟢 Enable" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            @try {
                if (!mgr.enabled && ![mgr hasValidCoordinates]) return;
                mgr.enabled = !mgr.enabled;
                if (mgr.enabled) [mgr resetCounters];
                [mgr saveSettings]; [AGStatusDot updateForWindow:(UIWindow *)gesture.view]; [AGMapViewController _showStatusToast];
            } @catch (NSException *e) {
                [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Enable/Disable crashed: %@", e]];
            }
        }]];

        // ── Diagnostics Submenu ──────────────────────────────────────────────
        [menu addAction:[UIAlertAction actionWithTitle:@"📊 Status & Logs" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            @try {
                UIAlertController *diag = [UIAlertController alertControllerWithTitle:@"📊 Diagnostics" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
                
                [diag addAction:[UIAlertAction actionWithTitle:@"📊 Live Stats" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                    @try {
                        NSString *summary = [mgr statusSummary];
                        UIAlertController *stats = [UIAlertController alertControllerWithTitle:@"📊 Runtime Stats" message:summary preferredStyle:UIAlertControllerStyleAlert];
                        [stats addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        [AGMapViewController _safePresent:stats];
                    } @catch (NSException *e) {
                        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Live Stats crashed: %@", e]];
                    }
                }]];
                
                [diag addAction:[UIAlertAction actionWithTitle:@"📋 View Debug Log" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                    @try {
                        NSString *logContent = [AGLogger readLog];
                        UIAlertController *logView = [UIAlertController alertControllerWithTitle:@"📋 Debug Log" message:logContent preferredStyle:UIAlertControllerStyleAlert];
                        [logView addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        [logView addAction:[UIAlertAction actionWithTitle:@"🗑️ Clear Log" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *clr) {
                            [AGLogger clearLog];
                            [AGLogger logEvent:@"LOG_CLEARED" details:@"User manually cleared debug log"];
                        }]];
                        [AGMapViewController _safePresent:logView];
                    } @catch (NSException *e) {
                        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"View Debug Log crashed: %@", e]];
                    }
                }]];

                [diag addAction:[UIAlertAction actionWithTitle:@"📂 Log Location" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                    @try {
                        NSString *path = [AGLogger logDirPath];
                        NSString *msg = [NSString stringWithFormat:
                            @"Logs are saved to:\n\n%@\n\n"
                             "📱 Open the Files app →\n"
                             "On My iPhone → [App Name] →\n"
                             "AGLocationPro → debug.log", path];
                        UIAlertController *loc = [UIAlertController alertControllerWithTitle:@"📂 Log File Location" message:msg preferredStyle:UIAlertControllerStyleAlert];
                        [loc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        [AGMapViewController _safePresent:loc];
                    } @catch (NSException *e) {
                        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Log Location crashed: %@", e]];
                    }
                }]];
                
                [diag addAction:[UIAlertAction actionWithTitle:@"🔄 Reset Counters" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *act) {
                    [mgr resetCounters];
                }]];
                
                [diag addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
                [AGMapViewController _safePresent:diag];
            } @catch (NSException *e) {
                [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Diagnostics menu crashed: %@", e]];
            }
        }]];

        [menu addAction:[UIAlertAction actionWithTitle:mgr.showStatusDot ? @"🔘 Hide Dot" : @"🔘 Show Dot" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            @try {
                mgr.showStatusDot = !mgr.showStatusDot; [mgr saveSettings]; [AGStatusDot updateForWindow:(UIWindow *)gesture.view];
            } @catch (NSException *e) {
                [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"Show/Hide Dot crashed: %@", e]];
            }
        }]];

        [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [AGMapViewController _safePresent:menu];
    } @catch (NSException *e) {
        [AGLogger log:@"ERROR" message:[NSString stringWithFormat:@"ag_handleTrigger crashed: %@", e]];
    }
}

%end

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#pragma mark - Constructor
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

%ctor {
    @autoreleasepool {
        @try {
            [AGLogger logEvent:@"BOOT" details:[NSString stringWithFormat:
                @"AGLocationPro v3.0 loaded | Bundle: %@ | PID: %d",
                [[NSBundle mainBundle] bundleIdentifier] ?: @"Unknown",
                [[NSProcessInfo processInfo] processIdentifier]]];
            AGLog(@"v3.0 Elite loaded. Trigger: 1.0s. Logger + Instrumentation active.");
            [AGLocationManager shared];
        } @catch (NSException *e) {
            // CRITICAL: The constructor MUST NOT crash the host app.
            // If we crash here, the user can't even open the app to remove the tweak.
            NSLog(@"[AGLocationPro] ⛔ CRITICAL: Constructor crashed — tweak disabled to protect host app: %@", e);
        }
    }
}
