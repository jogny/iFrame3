#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "PhotoLibrary.h"

static NSString *const folder = @"/var/mobile/Media/iFrame3Native";
static NSString *const settingsPath = @"/var/mobile/Media/iFrame3Native/settings.json";

/** record. Writes a timestamped event to the device log and rotates the previous log. */
static void record(NSString *message) {
    NSLog(@"iFrame3 Native %@", message);
    @synchronized (folder) {
        NSString *path = [folder stringByAppendingPathComponent:@"frame.log"];
        NSFileManager *manager = NSFileManager.defaultManager;
        if ([manager attributesOfItemAtPath:path error:nil].fileSize > 65536) {
            NSString *previous = [folder stringByAppendingPathComponent:@"frame.previous.log"];
            [manager removeItemAtPath:previous error:nil];
            [manager moveItemAtPath:path toPath:previous error:nil];
        }
        if (![manager fileExistsAtPath:path]) [manager createFileAtPath:path contents:nil attributes:nil];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
        [handle writeData:[[NSString stringWithFormat:@"%@ %@\n", NSDate.date, message] dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    }
}

/** loadSettings. Reads settings.json and fills in defaults for missing keys. */
static NSDictionary *loadSettings(void) {
    NSData *data = [NSData dataWithContentsOfFile:settingsPath];
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSMutableDictionary *d = [json isKindOfClass:NSDictionary.class] ? [json mutableCopy] : [NSMutableDictionary dictionary];
    if (![d[@"host"] isKindOfClass:NSString.class]) d[@"host"] = @"";
    if (![d[@"share"] isKindOfClass:NSString.class]) d[@"share"] = @"";
    if (![d[@"folder"] isKindOfClass:NSString.class]) d[@"folder"] = @"";
    if (![d[@"domain"] isKindOfClass:NSString.class]) d[@"domain"] = @"";
    if (![d[@"user"] isKindOfClass:NSString.class] || ![(NSString *)d[@"user"] length]) d[@"user"] = @"Guest";
    if (![d[@"smbPort"] isKindOfClass:NSNumber.class]) d[@"smbPort"] = @445;
    if (![d[@"cacheLimit"] isKindOfClass:NSNumber.class]) d[@"cacheLimit"] = @50;
    if (![d[@"maxPhotoWidth"] isKindOfClass:NSNumber.class]) d[@"maxPhotoWidth"] = @2048;
    if (![d[@"maxPhotoHeight"] isKindOfClass:NSNumber.class]) d[@"maxPhotoHeight"] = @1536;
    if (![d[@"slideshowIntervalSeconds"] isKindOfClass:NSNumber.class]) d[@"slideshowIntervalSeconds"] = @10;
    if (![d[@"showDate"] isKindOfClass:NSNumber.class]) d[@"showDate"] = @YES;
    if (![d[@"dateSide"] isKindOfClass:NSString.class]) d[@"dateSide"] = @"right";
    if (![d[@"showPath"] isKindOfClass:NSNumber.class]) d[@"showPath"] = @NO;
    if (![d[@"pathSide"] isKindOfClass:NSString.class]) d[@"pathSide"] = @"left";
    if (![d[@"showCounter"] isKindOfClass:NSNumber.class]) d[@"showCounter"] = @NO;
    if (![d[@"nightEnabled"] isKindOfClass:NSNumber.class]) d[@"nightEnabled"] = @NO;
    if (![d[@"nightStart"] isKindOfClass:NSString.class]) d[@"nightStart"] = @"00:30";
    if (![d[@"nightEnd"] isKindOfClass:NSString.class]) d[@"nightEnd"] = @"06:00";
    return [d copy];
}

/** saveSettings. Persists the settings dictionary as pretty-printed JSON. */
static BOOL saveSettings(NSDictionary *settings) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:settings options:NSJSONWritingPrettyPrinted error:nil];
    if (!data) return NO;
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [data writeToFile:settingsPath atomically:YES];
}

/** uncFromSettings. Builds a UNC-style path string from host, share and folder. */
static NSString *uncFromSettings(NSDictionary *d) {
    NSString *rest = [d[@"folder"] stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    if (rest.length) return [NSString stringWithFormat:@"\\\\%@\\%@\\%@", d[@"host"], d[@"share"], rest];
    return [NSString stringWithFormat:@"\\\\%@\\%@", d[@"host"], d[@"share"]];
}

/** parseUNC. Parses \\host\share\folder, //host/share/folder or smb://host/share/folder into settings keys. */
static BOOL parseUNC(NSString *input, NSMutableDictionary *out) {
    if (![input isKindOfClass:NSString.class]) return NO;
    NSString *s = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s.lowercaseString hasPrefix:@"smb://"]) s = [s substringFromIndex:6];
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByString:@"/"]) if (p.length) [parts addObject:p];
    if (parts.count < 2) return NO;
    out[@"host"] = parts[0];
    out[@"share"] = parts[1];
    NSArray *rest = [parts subarrayWithRange:NSMakeRange(2, parts.count - 2)];
    out[@"folder"] = [rest componentsJoinedByString:@"/"];
    return YES;
}

/** parseHHMM. Parses HH:MM into minutes since midnight, or -1 when invalid. */
static int parseHHMM(NSString *input) {
    if (![input isKindOfClass:NSString.class]) return -1;
    NSArray *parts = [[input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@":"];
    if (parts.count != 2) return -1;
    NSInteger h = [parts[0] integerValue], m = [parts[1] integerValue];
    if (h < 0 || h > 23 || m < 0 || m > 59) return -1;
    return (int)(h * 60 + m);
}

/** SettingsController. Launch menu for the share path, overlays, interval and counter. */
@interface SettingsController : UIViewController <UITextFieldDelegate>
@property(nonatomic, copy) void (^onStart)(NSDictionary *settings);
@end
@implementation SettingsController {
    UITextField *_pathField;
    UISwitch *_dateSwitch, *_pathSwitch, *_counterSwitch;
    UISegmentedControl *_dateSide, *_pathSide, *_interval;
    UISwitch *_nightSwitch;
    UITextField *_nightStart, *_nightEnd;
    UILabel *_error;
}
/** rowLabel:y:width:. Creates a white form row label at the given position. */
- (UILabel *)rowLabel:(NSString *)text y:(CGFloat)y width:(CGFloat)width {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(40, y, width, 34)];
    label.text = text;
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:21.0];
    return label;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.07 alpha:1.0];
    NSDictionary *cfg = loadSettings();
    CGFloat W = self.view.bounds.size.width;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, 34, W - 40, 42)];
    title.text = @"Настройки рамки";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:30.0];
    title.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:title];

    UILabel *pathTitle = [[UILabel alloc] initWithFrame:CGRectMake(40, 100, W - 80, 28)];
    pathTitle.text = @"Путь к папке SMB  (\\\\сервер\\шара\\папка):";
    pathTitle.textColor = [UIColor lightGrayColor];
    pathTitle.font = [UIFont systemFontOfSize:17.0];
    [self.view addSubview:pathTitle];

    _pathField = [[UITextField alloc] initWithFrame:CGRectMake(40, 132, W - 80, 46)];
    _pathField.backgroundColor = [UIColor whiteColor];
    _pathField.textColor = [UIColor blackColor];
    _pathField.font = [UIFont systemFontOfSize:22.0];
    _pathField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _pathField.autocorrectionType = UITextAutocorrectionTypeNo;
    _pathField.keyboardType = UIKeyboardTypeASCIICapable;
    _pathField.returnKeyType = UIReturnKeyDone;
    _pathField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _pathField.delegate = self;
    _pathField.layer.cornerRadius = 8.0;
    _pathField.clipsToBounds = YES;
    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 46)];
    _pathField.leftView = pad;
    _pathField.leftViewMode = UITextFieldViewModeAlways;
    _pathField.text = uncFromSettings(cfg);
    [self.view addSubview:_pathField];

    CGFloat y = 200;
    [self.view addSubview:[self rowLabel:@"Показывать дату" y:y width:240]];
    _dateSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(290, y + 1, 60, 36)];
    _dateSwitch.on = [cfg[@"showDate"] boolValue];
    [self.view addSubview:_dateSwitch];
    _dateSide = [[UISegmentedControl alloc] initWithItems:@[@"Слева", @"Справа"]];
    _dateSide.frame = CGRectMake(370, y, 210, 36);
    _dateSide.selectedSegmentIndex = [cfg[@"dateSide"] isEqualToString:@"left"] ? 0 : 1;
    [self.view addSubview:_dateSide];

    y += 58;
    [self.view addSubview:[self rowLabel:@"Показывать путь к файлу" y:y width:310]];
    _pathSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(350, y + 1, 60, 36)];
    _pathSwitch.on = [cfg[@"showPath"] boolValue];
    [self.view addSubview:_pathSwitch];
    _pathSide = [[UISegmentedControl alloc] initWithItems:@[@"Слева", @"Справа"]];
    _pathSide.frame = CGRectMake(430, y, 210, 36);
    _pathSide.selectedSegmentIndex = [cfg[@"pathSide"] isEqualToString:@"left"] ? 0 : 1;
    [self.view addSubview:_pathSide];

    y += 58;
    [self.view addSubview:[self rowLabel:@"Сколько фото показано" y:y width:330]];
    _counterSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(380, y + 1, 60, 36)];
    _counterSwitch.on = [cfg[@"showCounter"] boolValue];
    [self.view addSubview:_counterSwitch];

    y += 58;
    [self.view addSubview:[self rowLabel:@"Смена фото, сек" y:y width:240]];
    _interval = [[UISegmentedControl alloc] initWithItems:@[@"3", @"5", @"10", @"15", @"30"]];
    _interval.frame = CGRectMake(290, y, 340, 36);
    NSInteger cur = [cfg[@"slideshowIntervalSeconds"] integerValue];
    NSArray *choices = @[@3, @5, @10, @15, @30];
    NSInteger idx = [choices indexOfObject:@(cur)];
    _interval.selectedSegmentIndex = idx == NSNotFound ? 2 : idx;
    [self.view addSubview:_interval];

    y += 58;
    [self.view addSubview:[self rowLabel:@"Выключать экран ночью" y:y width:330]];
    _nightSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(380, y + 1, 60, 36)];
    _nightSwitch.on = [cfg[@"nightEnabled"] boolValue];
    [self.view addSubview:_nightSwitch];

    y += 52;
    UILabel *fromLabel = [[UILabel alloc] initWithFrame:CGRectMake(40, y, 40, 34)];
    fromLabel.text = @"с";
    fromLabel.textColor = [UIColor whiteColor];
    fromLabel.font = [UIFont systemFontOfSize:21.0];
    [self.view addSubview:fromLabel];
    _nightStart = [[UITextField alloc] initWithFrame:CGRectMake(80, y, 100, 36)];
    _nightStart.backgroundColor = [UIColor whiteColor];
    _nightStart.textColor = [UIColor blackColor];
    _nightStart.font = [UIFont systemFontOfSize:21.0];
    _nightStart.textAlignment = NSTextAlignmentCenter;
    _nightStart.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    _nightStart.delegate = self;
    _nightStart.layer.cornerRadius = 6.0;
    _nightStart.clipsToBounds = YES;
    _nightStart.text = cfg[@"nightStart"];
    [self.view addSubview:_nightStart];
    UILabel *toLabel = [[UILabel alloc] initWithFrame:CGRectMake(210, y, 50, 34)];
    toLabel.text = @"до";
    toLabel.textColor = [UIColor whiteColor];
    toLabel.font = [UIFont systemFontOfSize:21.0];
    [self.view addSubview:toLabel];
    _nightEnd = [[UITextField alloc] initWithFrame:CGRectMake(260, y, 100, 36)];
    _nightEnd.backgroundColor = [UIColor whiteColor];
    _nightEnd.textColor = [UIColor blackColor];
    _nightEnd.font = [UIFont systemFontOfSize:21.0];
    _nightEnd.textAlignment = NSTextAlignmentCenter;
    _nightEnd.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    _nightEnd.delegate = self;
    _nightEnd.layer.cornerRadius = 6.0;
    _nightEnd.clipsToBounds = YES;
    _nightEnd.text = cfg[@"nightEnd"];
    [self.view addSubview:_nightEnd];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(40, y + 56, W - 80, 26)];
    hint.text = @"Свайп влево — следующее фото, вправо — предыдущее.";
    hint.textColor = [UIColor grayColor];
    hint.font = [UIFont systemFontOfSize:16.0];
    [self.view addSubview:hint];

    _error = [[UILabel alloc] initWithFrame:CGRectMake(40, y + 90, W - 80, 54)];
    _error.textColor = [UIColor colorWithRed:1.0 green:0.35 blue:0.35 alpha:1.0];
    _error.font = [UIFont systemFontOfSize:17.0];
    _error.numberOfLines = 2;
    [self.view addSubview:_error];

    UIButton *start = [UIButton buttonWithType:UIButtonTypeSystem];
    start.frame = CGRectMake((W - 360) / 2.0, y + 165, 360, 58);
    start.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    [start setTitle:@"Запустить рамку" forState:UIControlStateNormal];
    [start setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    start.titleLabel.font = [UIFont boldSystemFontOfSize:24.0];
    start.layer.cornerRadius = 12.0;
    start.clipsToBounds = YES;
    [start addTarget:self action:@selector(startTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:start];
}
/** startTapped. Validates the path, saves the menu choices and starts the slideshow. */
- (void)startTapped {
    [_pathField resignFirstResponder];
    NSMutableDictionary *d = [loadSettings() mutableCopy];
    if (!parseUNC(_pathField.text, d)) {
        _error.text = @"Неверный путь. Пример: \\\\192.168.2.10\\media\\Фото\\TelOlya";
        return;
    }
    d[@"showDate"] = @(_dateSwitch.isOn);
    d[@"dateSide"] = _dateSide.selectedSegmentIndex == 0 ? @"left" : @"right";
    d[@"showPath"] = @(_pathSwitch.isOn);
    d[@"pathSide"] = _pathSide.selectedSegmentIndex == 0 ? @"left" : @"right";
    d[@"showCounter"] = @(_counterSwitch.isOn);
    static const NSInteger secs[5] = {3, 5, 10, 15, 30};
    NSInteger si = MAX(0, MIN(4, (NSInteger)_interval.selectedSegmentIndex));
    d[@"slideshowIntervalSeconds"] = @(secs[si]);
    int ns = parseHHMM(_nightStart.text), ne = parseHHMM(_nightEnd.text);
    if (ns < 0 || ne < 0) { _error.text = @"Время укажите как ЧЧ:ММ, например 00:30 и 06:00"; return; }
    d[@"nightEnabled"] = @(_nightSwitch.isOn);
    d[@"nightStart"] = [NSString stringWithFormat:@"%02d:%02d", ns / 60, ns % 60];
    d[@"nightEnd"] = [NSString stringWithFormat:@"%02d:%02d", ne / 60, ne % 60];
    if (!saveSettings(d)) { _error.text = @"Не удалось сохранить настройки"; return; }
    _error.text = @"";
    if (self.onStart) self.onStart(d);
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField { [textField resignFirstResponder]; return YES; }
@end

/** FrameController. Presents slides with transitions, overlays, swipes and caching. */
@interface FrameController : UIViewController
- (void)startWithSettings:(NSDictionary *)config;
- (void)stop;
@end
@implementation FrameController {
    UIView *_root;
    UIImageView *_photo;
    UILabel *_date, *_path, *_counter;
    PhotoLibrary *_library;
    dispatch_queue_t _worker;
    NSTimeInterval _interval;
    NSUInteger _generation, _ticks;
    BOOL _active, _hasPresented;
    CADisplayLink *_displayLink;
    FrameSlide *_pending;
    NSMutableArray *_history;
    NSInteger _histIndex;
    NSMutableSet *_shown;
    BOOL _showDate, _showPath, _showCounter, _dateLeft, _pathLeft;
    BOOL _night, _nightEnabled;
    int _nightStartMin, _nightEndMin;
    CGFloat _savedBrightness;
    NSTimer *_nightTimer;
}
/** loadView. Builds the photo view, overlay labels and swipe recognizers. */
- (void)loadView {
    _root = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    _root.backgroundColor = [UIColor blackColor];
    _root.userInteractionEnabled = YES;

    _photo = [[UIImageView alloc] initWithFrame:_root.bounds];
    _photo.backgroundColor = [UIColor blackColor];
    _photo.contentMode = UIViewContentModeCenter;
    _photo.image = [UIImage imageNamed:@"FrameMark"];
    _photo.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_root addSubview:_photo];

    _date = [[UILabel alloc] initWithFrame:CGRectZero];
    _date.textColor = UIColor.whiteColor;
    _date.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    _date.font = [UIFont systemFontOfSize:22.0];
    _date.textAlignment = NSTextAlignmentCenter;
    _date.layer.cornerRadius = 10.0;
    _date.clipsToBounds = YES;
    _date.hidden = YES;
    [_root addSubview:_date];

    _path = [[UILabel alloc] initWithFrame:CGRectZero];
    _path.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    _path.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    _path.font = [UIFont systemFontOfSize:7.0];
    _path.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _path.hidden = YES;
    [_root addSubview:_path];

    _counter = [[UILabel alloc] initWithFrame:CGRectZero];
    _counter.textColor = UIColor.whiteColor;
    _counter.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    _counter.font = [UIFont systemFontOfSize:7.0];
    _counter.textAlignment = NSTextAlignmentCenter;
    _counter.layer.cornerRadius = 8.0;
    _counter.clipsToBounds = YES;
    _counter.hidden = YES;
    [_root addSubview:_counter];

    UISwipeGestureRecognizer *left = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipedLeft:)];
    left.direction = UISwipeGestureRecognizerDirectionLeft;
    [_root addGestureRecognizer:left];
    UISwipeGestureRecognizer *right = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipedRight:)];
    right.direction = UISwipeGestureRecognizerDirectionRight;
    [_root addGestureRecognizer:right];

    _history = [NSMutableArray array];
    _shown = [NSMutableSet set];
    _histIndex = -1;
    self.view = _root;
    _worker = dispatch_queue_create("iframe3.native.photos", DISPATCH_QUEUE_SERIAL);
}
- (BOOL)prefersStatusBarHidden { return YES; }
/** startWithSettings:. Applies the chosen config and begins the slideshow. */
- (void)startWithSettings:(NSDictionary *)config {
    if (_active) return;
    [self loadViewIfNeeded];
    _active = YES;
    _interval = MAX(1.0, [config[@"slideshowIntervalSeconds"] doubleValue]);
    _showDate = [config[@"showDate"] boolValue];
    _dateLeft = [config[@"dateSide"] isEqualToString:@"left"];
    _showPath = [config[@"showPath"] boolValue];
    _pathLeft = [config[@"pathSide"] isEqualToString:@"left"];
    _showCounter = [config[@"showCounter"] boolValue];
    _nightEnabled = [config[@"nightEnabled"] boolValue];
    _nightStartMin = parseHHMM(config[@"nightStart"]);
    _nightEndMin = parseHHMM(config[@"nightEnd"]);
    if (_nightStartMin < 0) _nightStartMin = 30;
    if (_nightEndMin < 0) _nightEndMin = 360;
    _night = NO;
    _photo.hidden = NO;
    _hasPresented = NO;
    [_nightTimer invalidate];
    _nightTimer = [NSTimer scheduledTimerWithTimeInterval:5.0 target:self selector:@selector(nightTick:) userInfo:nil repeats:YES];
    _date.hidden = YES; _path.hidden = YES; _counter.hidden = YES;
    [_history removeAllObjects];
    _histIndex = -1;
    NSDictionary *cfg = [config copy];
    dispatch_async(_worker, ^{
        NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        NSURL *cache = [base URLByAppendingPathComponent:@"iFrame3Native/Photos" isDirectory:YES];
        self->_library = [[PhotoLibrary alloc] initWithSettings:cfg cacheDirectory:cache];
    });
    [self updateNight];
    [self next];
}
- (void)stop {
    _active = NO;
    [_nightTimer invalidate]; _nightTimer = nil;
    if (_night) { UIScreen.mainScreen.brightness = _savedBrightness > 0.01 ? _savedBrightness : 1.0; _night = NO; }
    _photo.hidden = NO;
    ++_generation;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_displayLink invalidate]; _displayLink = nil;
    _pending = nil;
    [_history removeAllObjects];
    _histIndex = -1;
    [_photo.layer removeAllAnimations];
    _photo.transform = CGAffineTransformIdentity;
    _photo.alpha = 1.0;
    if (_worker) dispatch_async(_worker, ^{ self->_library = nil; });
}
/** viewDidLayoutSubviews. Positions labels according to the chosen sides. */
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat W = _root.bounds.size.width, H = _root.bounds.size.height;
    if (!_date.hidden) {
        [_date sizeToFit];
        CGFloat w = _date.frame.size.width + 28.0, h = 38.0;
        CGFloat x = _dateLeft ? 24.0 : (W - w - 24.0);
        _date.frame = CGRectMake(floor(x), H - h - 24.0, w, h);
    }
    if (!_path.hidden) {
        [_path sizeToFit];
        CGFloat maxW = W - 24.0;
        CGFloat w = MIN(_path.frame.size.width + 12.0, maxW), h = 15.0;
        CGFloat x = _pathLeft ? 12.0 : (W - w - 12.0);
        _path.frame = CGRectMake(floor(x), 10.0, w, h);
    }
    if (!_counter.hidden) {
        [_counter sizeToFit];
        CGFloat w = _counter.frame.size.width + 12.0, h = 15.0;
        CGFloat x = _pathLeft ? (W - w - 12.0) : 12.0;
        _counter.frame = CGRectMake(floor(x), 10.0, w, h);
    }
}
/** presentSlide:animated:. Shows a slide with a random transition and refreshes overlays. */
- (void)presentSlide:(FrameSlide *)slide animated:(BOOL)animated {
    _date.text = slide.dateText;
    _date.hidden = !(_showDate && slide.dateText.length);
    _path.text = slide.filePath;
    _path.hidden = !(_showPath && slide.filePath.length);
    if (slide.filePath.length) [_shown addObject:slide.filePath];
    _counter.text = [NSString stringWithFormat:@"%lu", (unsigned long)_shown.count];
    _counter.hidden = !_showCounter;
    [self.view setNeedsLayout];

    _photo.contentMode = UIViewContentModeScaleAspectFit;
    [_photo.layer removeAllAnimations];
    _photo.transform = CGAffineTransformIdentity;
    _photo.alpha = 1.0;
    UIImage *image = slide.image;
    if (!animated) {
        _photo.image = image;
    } else {
        CGSize size = _photo.bounds.size;
        NSUInteger kind = arc4random_uniform(6);
        if (kind == 0) {
            [UIView transitionWithView:_photo duration:0.7 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:^{
                self->_photo.image = image;
            } completion:nil];
        } else if (kind == 1) {
            [UIView transitionWithView:_photo duration:0.7 options:UIViewAnimationOptionTransitionFlipFromRight | UIViewAnimationOptionAllowUserInteraction animations:^{
                self->_photo.image = image;
            } completion:nil];
        } else {
            _photo.image = image;
            if (kind == 2) _photo.transform = CGAffineTransformMakeTranslation(size.width, 0);
            else if (kind == 3) _photo.transform = CGAffineTransformMakeTranslation(-size.width, 0);
            else if (kind == 4) { _photo.transform = CGAffineTransformMakeScale(1.18, 1.18); _photo.alpha = 0.0; }
            else { _photo.transform = CGAffineTransformMakeScale(0.82, 0.82); _photo.alpha = 0.0; }
            [UIView animateWithDuration:0.7 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseInOut animations:^{
                self->_photo.transform = CGAffineTransformIdentity;
                self->_photo.alpha = 1.0;
            } completion:nil];
        }
    }
    _hasPresented = YES;
    _pending = slide;
    _ticks = 0;
    [_displayLink invalidate];
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayed:)];
    [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
/** next. Loads a new slide off the main thread, appends it to history and presents it. */
- (void)next {
    if (!_active) return;
    if (_night) { [self performSelector:@selector(next) withObject:nil afterDelay:30]; return; }
    NSUInteger token = _generation;
    dispatch_async(_worker, ^{
        @autoreleasepool {
            FrameSlide *slide = [self->_library nextSlide];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_active || self->_generation != token) return;
                if (self->_night) return;
                if (!slide.image) {
                    [self performSelector:@selector(next) withObject:nil afterDelay:1];
                    return;
                }
                if (self->_histIndex + 1 < (NSInteger)self->_history.count)
                    [self->_history removeObjectsInRange:NSMakeRange(self->_histIndex + 1, self->_history.count - self->_histIndex - 1)];
                [self->_history addObject:slide];
                if (self->_history.count > 5) [self->_history removeObjectAtIndex:0];
                self->_histIndex = (NSInteger)self->_history.count - 1;
                [self presentSlide:slide animated:self->_hasPresented];
            });
        }
    });
}
/** swipedLeft:. Advances to the next photo (forward in history or a fresh slide). */
- (void)swipedLeft:(UISwipeGestureRecognizer *)gesture {
    if (!_active || _night) return;
    ++_generation;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(next) object:nil];
    [_displayLink invalidate]; _displayLink = nil; _pending = nil;
    if (_histIndex + 1 < (NSInteger)_history.count) {
        _histIndex++;
        [self presentSlide:_history[_histIndex] animated:YES];
    } else {
        [self next];
    }
}
/** swipedRight:. Goes back to the previous photo; on the first photo resumes the slideshow. */
- (void)swipedRight:(UISwipeGestureRecognizer *)gesture {
    if (!_active || _night) return;
    ++_generation;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(next) object:nil];
    [_displayLink invalidate]; _displayLink = nil; _pending = nil;
    if (_histIndex > 0) {
        _histIndex--;
        [self presentSlide:_history[_histIndex] animated:YES];
    } else if (_histIndex == 0) {
        [self presentSlide:_history[0] animated:YES];
    } else {
        [self next];
    }
}
/** isNightNow. Returns YES when the current clock time falls inside the night window. */
- (BOOL)isNightNow {
    if (!_nightEnabled || _nightStartMin == _nightEndMin) return NO;
    NSDateComponents *c = [[NSCalendar currentCalendar] components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:[NSDate date]];
    int now = (int)(c.hour * 60 + c.minute);
    if (_nightStartMin < _nightEndMin) return now >= _nightStartMin && now < _nightEndMin;
    return now >= _nightStartMin || now < _nightEndMin;
}
- (void)nightTick:(NSTimer *)timer { [self updateNight]; }
/** updateNight. Blanks the screen and dims the backlight during the night window, then resumes. */
- (void)updateNight {
    if (!_active) return;
    BOOL should = [self isNightNow];
    if (should == _night) return;
    if (should) {
        _night = YES;
        ++_generation;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(next) object:nil];
        [_displayLink invalidate]; _displayLink = nil; _pending = nil;
        _photo.hidden = YES; _date.hidden = YES; _path.hidden = YES; _counter.hidden = YES;
        _savedBrightness = UIScreen.mainScreen.brightness;
        UIScreen.mainScreen.brightness = 0.0;
        record(@"night mode on");
    } else {
        _night = NO;
        UIScreen.mainScreen.brightness = _savedBrightness > 0.01 ? _savedBrightness : 1.0;
        _photo.hidden = NO;
        record(@"night mode off");
        [self next];
    }
}
/** displayed:. Waits for two display ticks before caching the image and scheduling the next slide. */
- (void)displayed:(CADisplayLink *)link {
    if (++_ticks < 2) return;
    [link invalidate]; _displayLink = nil;
    FrameSlide *slide = _pending;
    _pending = nil;
    record(slide.fromCache ? @"displayed cache" : @"displayed share");
    if (!slide.fromCache) dispatch_async(_worker, ^{
        @autoreleasepool { record([self->_library saveDisplayed:slide] ? @"cached" : @"cache write failed"); }
    });
    [self performSelector:@selector(next) withObject:nil afterDelay:_interval];
}
@end

/** FrameApp. Owns the window, settings menu and slideshow controller. */
@interface FrameApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@property(nonatomic,strong) FrameController *frame;
@property(nonatomic,strong) SettingsController *menu;
@property(nonatomic,strong) NSDictionary *currentSettings;
@end
@implementation FrameApp
/** showFrameWithSettings:. Installs the frame controller and starts the slideshow. */
- (void)showFrameWithSettings:(NSDictionary *)settings {
    self.currentSettings = settings;
    if (!self.frame) self.frame = [FrameController new];
    if (self.window.rootViewController != self.frame) self.window.rootViewController = self.frame;
    [self.window makeKeyAndVisible];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    [self.frame startWithSettings:settings];
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    NSURL *url = options[UIApplicationLaunchOptionsURLKey];
    NSDictionary *saved = loadSettings();
    BOOL hasShare = [saved[@"host"] length] > 0 && [saved[@"share"] length] > 0;
    if (url && hasShare) {
        [self showFrameWithSettings:saved];
    } else {
        SettingsController *menu = [SettingsController new];
        __weak FrameApp *weakSelf = self;
        menu.onStart = ^(NSDictionary *chosen) { [weakSelf showFrameWithSettings:chosen]; };
        self.menu = menu;
        self.window.rootViewController = menu;
        [self.window makeKeyAndVisible];
    }
    return YES;
}
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)options {
    if (!self.currentSettings) {
        NSDictionary *saved = loadSettings();
        if ([saved[@"host"] length] && [saved[@"share"] length]) [self showFrameWithSettings:saved];
    }
    return YES;
}
- (void)applicationDidBecomeActive:(UIApplication *)app {
    if (self.currentSettings && self.window.rootViewController == self.frame) {
        app.idleTimerDisabled = YES;
        [self.frame startWithSettings:self.currentSettings];
    }
}
- (void)applicationWillResignActive:(UIApplication *)app {
    app.idleTimerDisabled = NO;
    if (self.frame) [self.frame stop];
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(FrameApp.class)); }
}