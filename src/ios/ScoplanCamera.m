#import "ScoplanCamera.h"
#import "UIScoplanCamera.h"
#import "UIImagePickerDelegate.h"
#import "UICustomPickerController.h"
@import AVFoundation;

/********* ScoplanCamera.m Cordova Plugin Implementation *******/

// Tags des vues de l'overlay (multicam.xib + vues ajoutées ici).
static const NSInteger kTagTakeButton = 1;
static const NSInteger kTagOkButton = 2;
static const NSInteger kTagSouche = 3;
static const NSInteger kTagTopBar = 11;
static const NSInteger kTagBackButton = 12;
static const NSInteger kTagEditButton = 14;
static const NSInteger kTagFlashButton = 30;
static const NSInteger kTagBadge = 99;

// Barre du haut, alignée sur Android : boutons ronds de 44 pt, marge 12 pt sous la zone sûre, 16 pt sur les côtés.
static const CGFloat kRoundSize = 44.0;
static const CGFloat kBarMarginTop = 12.0;
static const CGFloat kBarSidePadding = 16.0;

@interface ScoplanCamera()
    @property (nonatomic) UIImagePickerDelegate * pickerdelegate;
    @property (nonatomic) UIView * overLayView;
    @property (nonatomic) UICustomPickerController *cameraUI;
    @property int photoLimit;
    @property int currentCount;
    @property (nonatomic) CGAffineTransform baseTransform;
    @property (nonatomic) CGFloat currentZoomFactor;
    @property (nonatomic) CGFloat pinchBaseZoom;
    @property (nonatomic, copy) NSString *badgeText;
    /** Fermeture laissée au web (closeCamera) : il affiche sa page derrière la caméra avant qu'elle disparaisse. */
    @property (nonatomic) BOOL deferClose;
    @property (nonatomic) BOOL flashOn;
    /** Éditeur web en cours : la caméra est fermée (pauseCamera) en attendant resumeCamera. */
    @property (nonatomic) BOOL editing;
@end

@implementation ScoplanCamera

#pragma mark - Helpers

- (CGFloat)safeTop {
    CGFloat safeTop = 0;
    if (@available(iOS 11.0, *)) {
        UIWindow *window = UIApplication.sharedApplication.keyWindow;
        if (window) safeTop = window.safeAreaInsets.top;
    }
    return safeTop < 20 ? 20 : safeTop;
}

- (UIView *)overlayViewWithTag:(NSInteger)tag {
    return [self.overLayView viewWithTag:tag];
}

/** Bouton rond (fond semi-transparent ou bleu) avec un symbole SF blanc. */
- (UIButton *)roundButtonWithSymbol:(NSString *)symbol background:(UIColor *)background tag:(NSInteger)tag {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = tag;
    button.backgroundColor = background;
    button.layer.cornerRadius = kRoundSize / 2.0;
    button.layer.masksToBounds = YES;
    button.tintColor = [UIColor whiteColor];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
        [button setImage:[UIImage systemImageNamed:symbol withConfiguration:config] forState:UIControlStateNormal];
    }
    return button;
}

#pragma mark - Overlay

/**
 * Barre du haut comme sur Android : retour à gauche ; annoter (bleu) puis flash à droite.
 * Les vues d'origine du xib (fond bleu, libellé, flèches) sont remplacées.
 */
- (void)setupTopBar {
    UIView *topBar = [self overlayViewWithTag:kTagTopBar];
    if (topBar == nil) return;
    for (UIView *subview in [topBar.subviews copy]) {
        [subview removeFromSuperview];
    }
    topBar.backgroundColor = [UIColor clearColor];
    topBar.translatesAutoresizingMaskIntoConstraints = YES;
    topBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleBottomMargin;

    CGFloat screenWidth = [[UIScreen mainScreen] bounds].size.width;
    topBar.frame = CGRectMake(0, [self safeTop] + kBarMarginTop, screenWidth, kRoundSize);

    UIColor *dark = [UIColor colorWithWhite:0 alpha:0.45];
    UIColor *blue = [UIColor colorWithRed:0x5B / 255.0 green:0x9B / 255.0 blue:0xD5 / 255.0 alpha:1];

    UIButton *back = [self roundButtonWithSymbol:@"chevron.left" background:dark tag:kTagBackButton];
    back.frame = CGRectMake(kBarSidePadding, 0, kRoundSize, kRoundSize);
    back.accessibilityLabel = @"Retour";
    [back addTarget:self action:@selector(cancelConfirm:) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:back];

    UIButton *edit = [self roundButtonWithSymbol:@"pencil" background:blue tag:kTagEditButton];
    edit.frame = CGRectMake(screenWidth - kBarSidePadding - 56 - kRoundSize, 0, kRoundSize, kRoundSize);
    edit.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    edit.accessibilityLabel = @"Dessiner sur la photo";
    [edit addTarget:self action:@selector(editClicked:) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:edit];
}

/** Flash : toujours visible en haut à droite (hors de la barre, qui n'apparaît qu'après la 1re photo). */
- (void)setupFlashButton {
    UIColor *dark = [UIColor colorWithWhite:0 alpha:0.45];
    UIButton *flash = [self roundButtonWithSymbol:@"bolt.slash.fill" background:dark tag:kTagFlashButton];
    CGFloat screenWidth = [[UIScreen mainScreen] bounds].size.width;
    flash.frame = CGRectMake(screenWidth - kBarSidePadding - kRoundSize, [self safeTop] + kBarMarginTop, kRoundSize, kRoundSize);
    flash.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    flash.accessibilityLabel = @"Flash";
    [flash addTarget:self action:@selector(flashClicked:) forControlEvents:UIControlEventTouchUpInside];
    flash.hidden = ![UIImagePickerController isFlashAvailableForCameraDevice:UIImagePickerControllerCameraDeviceRear];
    [self.overLayView addSubview:flash];
}

- (void)flashClicked:(id)sender {
    self.flashOn = !self.flashOn;
    self.cameraUI.cameraFlashMode = self.flashOn ? UIImagePickerControllerCameraFlashModeOn : UIImagePickerControllerCameraFlashModeOff;
    UIButton *flash = (UIButton *)[self overlayViewWithTag:kTagFlashButton];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
        [flash setImage:[UIImage systemImageNamed:(self.flashOn ? @"bolt.fill" : @"bolt.slash.fill") withConfiguration:config] forState:UIControlStateNormal];
    }
    flash.tintColor = self.flashOn ? [UIColor colorWithRed:1.0 green:0.843 blue:0.0 alpha:1.0] : [UIColor whiteColor];
}

/** Barre du haut, bouton OK/X et miniature selon qu'il y a des photos (comme defineViewVisibility sur Android). */
- (void)defineViewVisibility {
    BOOL hasPictures = mpictures.count > 0;
    UIView *topBar = [self overlayViewWithTag:kTagTopBar];
    UIButton *okBtn = (UIButton *)[self overlayViewWithTag:kTagOkButton];
    UIImageView *souche = (UIImageView *)[self overlayViewWithTag:kTagSouche];
    [okBtn setTitle:(hasPictures ? @"OK" : @"X") forState:UIControlStateNormal];
    if (hasPictures) {
        CGFloat screenWidth = [[UIScreen mainScreen] bounds].size.width;
        topBar.frame = CGRectMake(0, [self safeTop] + kBarMarginTop, screenWidth, kRoundSize);
        souche.image = [UIImage imageWithContentsOfFile:[mpictures lastObject]];
    } else {
        souche.image = nil;
    }
    [topBar setHidden:!hasPictures];
}

#pragma mark - Actions

-(void)cancelConfirm:(id)sender{
    if (mpictures.count == 0) {
        [self dismissCam];
        return;
    }
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Attention" message:@"Voulez-vous sortir sans enregistrer la photo" preferredStyle:UIAlertControllerStyleAlert];
    // « Non » laisse la liste intacte : elle n'est vidée que dans le « Oui ».
    UIAlertAction* nonAction = [UIAlertAction actionWithTitle:@"Non" style:UIAlertActionStyleDefault handler:nil];
    [alert addAction:nonAction];
    UIAlertAction* okAction = [UIAlertAction actionWithTitle:@"Oui" style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        [self->mpictures removeAllObjects];
        [self dismissCam];
    }];
    [alert addAction:okAction];
    [self.cameraUI presentViewController:alert animated:YES completion:nil];
}

-(void)cancelClicked:(id)sender{
    [self dismissCam];
}

-(void)editClicked:(id)sender{
    [self requestEdit];
}

- (void) ShowAlert:(NSString *)Message {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Attention" message:Message preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* okAction = [UIAlertAction actionWithTitle:@"Ok" style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        [self dismissCam];
    }];
    [alert addAction:okAction];
    [self.cameraUI presentViewController:alert animated:YES completion:nil];
}

-(void)takenClicked:(id)sender{
    if(mpictures.count + self.currentCount >= self.photoLimit) {
        [self ShowAlert:[NSString stringWithFormat:@"La prise de photos est limitée à %d par envoi", self.photoLimit]];
    } else {
        [self shoot];
    }
}

-(void)setPreview:(UIImage*)img{
    UIImageView * imagePreview = ((UIImageView *)[self overlayViewWithTag:kTagSouche]);
    [imagePreview setImage:img];
}

- (void)insertPicture:(NSString*)url{
    [mpictures addObject:url];
    dispatch_async(dispatch_get_main_queue(), ^{
        UIButton* okBtn = (UIButton *)[self overlayViewWithTag:kTagOkButton];
        [okBtn setTitle:@"OK" forState:UIControlStateNormal];
        UIView* topBar = [self overlayViewWithTag:kTagTopBar];
        CGFloat screenWidth = [[UIScreen mainScreen] bounds].size.width;
        topBar.frame = CGRectMake(0, [self safeTop] + kBarMarginTop, screenWidth, kRoundSize);
        [topBar setHidden:NO];
    });
}

#pragma mark - Zoom

-(void)applyZoom:(CGFloat)zoomFactor{
    self.currentZoomFactor = zoomFactor;
    CGAffineTransform zoomTransform = CGAffineTransformScale(self.baseTransform, zoomFactor, zoomFactor);
    self.cameraUI.cameraViewTransform = zoomTransform;
    [self updateZoomButtonHighlights];
}

-(void)updateZoomButtonHighlights{
    UIButton *btn05 = (UIButton *)[self overlayViewWithTag:21];
    UIButton *btn1x = (UIButton *)[self overlayViewWithTag:22];
    UIButton *btn2x = (UIButton *)[self overlayViewWithTag:23];
    UIColor *gold = [UIColor colorWithRed:1.0 green:0.843 blue:0.0 alpha:1.0];
    UIColor *white = [UIColor whiteColor];

    if (self.currentZoomFactor < 0.8) {
        [btn05 setTitleColor:gold forState:UIControlStateNormal];
        [btn1x setTitleColor:white forState:UIControlStateNormal];
        [btn2x setTitleColor:white forState:UIControlStateNormal];
    } else if (self.currentZoomFactor < 1.5) {
        [btn05 setTitleColor:white forState:UIControlStateNormal];
        [btn1x setTitleColor:gold forState:UIControlStateNormal];
        [btn2x setTitleColor:white forState:UIControlStateNormal];
    } else {
        [btn05 setTitleColor:white forState:UIControlStateNormal];
        [btn1x setTitleColor:white forState:UIControlStateNormal];
        [btn2x setTitleColor:gold forState:UIControlStateNormal];
    }
}

-(void)zoom05xClicked:(id)sender{
    [self applyZoom:0.5];
}

-(void)zoom1xClicked:(id)sender{
    [self applyZoom:1.0];
}

-(void)zoom2xClicked:(id)sender{
    [self applyZoom:2.0];
}

-(void)handlePinchZoom:(UIPinchGestureRecognizer *)pinch{
    if (pinch.state == UIGestureRecognizerStateBegan) {
        self.pinchBaseZoom = self.currentZoomFactor;
    } else if (pinch.state == UIGestureRecognizerStateChanged) {
        CGFloat newZoom = self.pinchBaseZoom * pinch.scale;
        // Clamp between 1.0x and 10x (UIImagePickerController doesn't support < 1.0)
        newZoom = MAX(1.0, MIN(newZoom, 10.0));
        [self applyZoom:newZoom];
    }
}

#pragma mark - Session

/** Fin de session (OK, annulation, limite atteinte) : renvoie les photos ; ferme la caméra sauf si deferClose. */
- (void)dismissCam{
    if (mcallback == nil) return;
    CDVPluginResult* pluginResult = [CDVPluginResult
                                     resultWithStatus:CDVCommandStatus_OK
                                     messageAsArray:[mpictures copy]];
    NSString *callbackId = mcallback.callbackId;
    mcallback = nil;
    if (self.deferClose) {
        // La caméra reste affichée : le web ouvre sa page derrière elle puis appelle closeCamera.
        [self.commandDelegate sendPluginResult:pluginResult callbackId:callbackId];
        return;
    }
    [self.cameraUI dismissViewControllerAnimated:TRUE completion:nil];
    [self.commandDelegate sendPluginResult:pluginResult callbackId:callbackId];
}

- (void)requestEdit {
    if (mcallback == nil || mpictures.count == 0 || self.editing) return;
    NSUInteger index = mpictures.count - 1;
    NSDictionary *event = @{ @"type": @"edit", @"path": mpictures[index], @"index": @(index) };
    CDVPluginResult *result = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK messageAsDictionary:event];
    [result setKeepCallbackAsBool:YES];
    self.editing = YES;
    [self.commandDelegate sendPluginResult:result callbackId:mcallback.callbackId];
}

/** Éditeur web ouvert derrière la caméra : on la retire (sans animation) pour le révéler. */
- (void)pauseCamera:(CDVInvokedUrlCommand*)command {
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^done)(void) = ^{
            [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK] callbackId:command.callbackId];
        };
        if (self.cameraUI != nil && self.cameraUI.presentingViewController != nil) {
            [self.cameraUI dismissViewControllerAnimated:NO completion:done];
        } else {
            done();
        }
    });
}

/**
 * Retour de l'éditeur web : applique la photo annotée (ou la retire) et réaffiche la caméra.
 * Le succès n'est envoyé qu'une fois la caméra réaffichée : le web peut alors fermer son éditeur.
 */
- (void)resumeCamera:(CDVInvokedUrlCommand*)command {
    NSDictionary *options = command.arguments.count > 0 && [command.arguments[0] isKindOfClass:[NSDictionary class]]
        ? command.arguments[0] : @{};
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^done)(void) = ^{
            [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK] callbackId:command.callbackId];
        };
        if (!self.editing) {
            done();
            return;
        }
        self.editing = NO;
        [self applyEdit:options];
        if (self.cameraUI == nil || mcallback == nil || self.cameraUI.presentingViewController != nil) {
            done();
            return;
        }
        [self.viewController presentViewController:self.cameraUI animated:NO completion:done];
    });
}

/** { index, path } = photo annotée ; { index, removed: true } = photo retirée ; { index } = rien de changé. */
- (void)applyEdit:(NSDictionary *)options {
    id indexValue = options[@"index"];
    NSInteger index = [indexValue isKindOfClass:[NSNumber class]] ? [indexValue integerValue] : -1;
    if (index >= 0 && index < (NSInteger)mpictures.count) {
        if ([options[@"removed"] boolValue]) {
            [mpictures removeObjectAtIndex:index];
        } else if ([options[@"path"] isKindOfClass:[NSString class]]) {
            NSString *path = options[@"path"];
            if ([path hasPrefix:@"file://"]) {
                path = [NSURL URLWithString:path].path ?: [path substringFromIndex:7];
            }
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                mpictures[index] = path;
            }
        }
    }
    [self defineViewVisibility];
}

/** Ferme la caméra laissée ouverte par deferClose (sans effet si elle est déjà fermée). */
- (void)closeCamera:(CDVInvokedUrlCommand*)command {
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^done)(void) = ^{
            [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK] callbackId:command.callbackId];
        };
        self.deferClose = NO;
        self.editing = NO;
        if (self.cameraUI != nil && self.cameraUI.presentingViewController != nil) {
            [self.cameraUI dismissViewControllerAnimated:NO completion:done];
        } else {
            done();
        }
    });
}

- (void) takePictures:(CDVInvokedUrlCommand*)command {
    NSDictionary *options = [command.arguments objectAtIndex:0];
    self.photoLimit = [options[@"photoLimit"] intValue];
    NSDictionary *options2 = [command.arguments objectAtIndex:1];
    self.currentCount = [options2[@"currentCount"] intValue];
    // Options facultatives (arg 2) : { deferClose, badgeText } ; absentes = comportement d'origine.
    self.badgeText = nil;
    self.deferClose = NO;
    if (command.arguments.count > 2 && [command.arguments[2] isKindOfClass:[NSDictionary class]]) {
        NSDictionary *extra = command.arguments[2];
        id badge = extra[@"badgeText"];
        if ([badge isKindOfClass:[NSString class]] && [(NSString *)badge length] > 0) {
            self.badgeText = badge;
        }
        self.deferClose = [extra[@"deferClose"] boolValue];
    }
    self.editing = NO;
    self.flashOn = NO;
    [[UIDevice currentDevice] setValue:
     [NSNumber numberWithInteger: UIInterfaceOrientationPortrait]
                                forKey:@"orientation"];
    mcallback = command;
    mpictures = [[NSMutableArray alloc]init];
    [self.commandDelegate runInBackground: ^{
        CDVPluginResult* pluginResult = [CDVPluginResult
            resultWithStatus:CDVCommandStatus_NO_RESULT
                                         messageAsArray:self->mpictures];
        [pluginResult setKeepCallback:[[NSNumber alloc] initWithBool:TRUE]];
        self.pickerdelegate = [[UIImagePickerDelegate alloc]init];
        [self.pickerdelegate setCam:self];
        [self.commandDelegate sendPluginResult:pluginResult callbackId:command.callbackId];
        dispatch_async( dispatch_get_main_queue(), ^{
            NSBundle *nsbundle = [NSBundle mainBundle];
            NSArray * nib =  [nsbundle loadNibNamed:@"multicam" owner:self.viewController options:nil];
            self.overLayView = [nib objectAtIndex:0];
            // Le xib fait 375 pt de large : on le met à la taille de l'écran avant de placer les boutons,
            // sinon ceux ancrés à droite sont décalés hors écran quand l'overlay s'agrandit.
            self.overLayView.frame = [[UIScreen mainScreen] bounds];
            [self.overLayView layoutIfNeeded];
            UIButton *takeBtn = (UIButton *)[self.overLayView viewWithTag:kTagTakeButton];
            [takeBtn addTarget: self action: @selector(takenClicked:) forControlEvents: UIControlEventTouchUpInside];
            UIButton *okBtn = (UIButton *)[self.overLayView viewWithTag:kTagOkButton];
            [okBtn setTitle:@"X" forState:UIControlStateNormal];
            [okBtn addTarget: self action: @selector(cancelClicked:) forControlEvents: UIControlEventTouchUpInside];
            [self setupTopBar];
            [self setupFlashButton];
            // Zoom buttons
            UIButton *zoom05Btn = (UIButton *)[self.overLayView viewWithTag:21];
            UIButton *zoom1xBtn = (UIButton *)[self.overLayView viewWithTag:22];
            UIButton *zoom2xBtn = (UIButton *)[self.overLayView viewWithTag:23];
            [zoom05Btn addTarget:self action:@selector(zoom05xClicked:) forControlEvents:UIControlEventTouchUpInside];
            [zoom1xBtn addTarget:self action:@selector(zoom1xClicked:) forControlEvents:UIControlEventTouchUpInside];
            [zoom2xBtn addTarget:self action:@selector(zoom2xClicked:) forControlEvents:UIControlEventTouchUpInside];
            // UIImagePickerController does not support ultra-wide — always hide 0.5x
            zoom05Btn.hidden = YES;
            // Pinch-to-zoom
            UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handlePinchZoom:)];
            [self.overLayView addGestureRecognizer:pinch];
            UIImageView * imagePreview = ((UIImageView *)[self.overLayView viewWithTag:kTagSouche]);
            imagePreview.image = nil;
            [self addBadgeToOverlay];
            [self.webView addSubview:self.overLayView];
            [self startCameraControllerFromViewController:self.viewController usingDelegate:self->_pickerdelegate];
        } );
    }];
}

// Pastille d'information (ex. « Dictée en pause ») en haut de l'aperçu, sous la barre des boutons ; sans effet si badgeText est vide.
- (void)addBadgeToOverlay {
    if (self.badgeText.length == 0 || self.overLayView == nil) return;
    UILabel *label = [[UILabel alloc] init];
    label.text = [NSString stringWithFormat:@"⏸  %@", self.badgeText];
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    label.userInteractionEnabled = NO;
    label.tag = kTagBadge;
    [label sizeToFit];
    CGFloat width = label.frame.size.width + 28;
    CGFloat height = label.frame.size.height + 12;
    CGFloat screenWidth = [[UIScreen mainScreen] bounds].size.width;
    // Sous la barre des boutons (marge 12 + 44) avec 10 pt d'écart, comme sur Android.
    label.frame = CGRectMake((screenWidth - width) / 2.0, [self safeTop] + kBarMarginTop + kRoundSize + 10, width, height);
    label.layer.cornerRadius = height / 2.0;
    label.layer.masksToBounds = YES;
    label.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.overLayView addSubview:label];
}

- (void) shoot{
    [self.cameraUI takePicture];
}

- (BOOL) startCameraControllerFromViewController: (UIViewController*) controller
                                   usingDelegate: (id <UIImagePickerControllerDelegate,
                                                   UINavigationControllerDelegate>) delegate {

    if (([UIImagePickerController isSourceTypeAvailable:
          UIImagePickerControllerSourceTypeCamera] == NO)
        || (delegate == nil)
        || (controller == nil))
        return NO;

    self.cameraUI = [[UICustomPickerController alloc] init];
    self.cameraUI.sourceType = UIImagePickerControllerSourceTypeCamera;
    self.cameraUI.showsCameraControls = NO;
    self.cameraUI.cameraCaptureMode = UIImagePickerControllerCameraCaptureModePhoto;
    self.cameraUI.cameraFlashMode = UIImagePickerControllerCameraFlashModeOff;
    self.cameraUI.allowsEditing = NO;
    self.cameraUI.delegate = delegate;
    // La webview reste dans la fenêtre sous la caméra : l'éditeur web (ou la page suivante, avec deferClose)
    // peut s'y afficher pendant que la caméra est encore à l'écran.
    self.cameraUI.modalPresentationStyle = UIModalPresentationOverFullScreen;
    self.overLayView.frame = self.cameraUI.cameraOverlayView.frame;
    self.overLayView.backgroundColor = [UIColor clearColor];
    self.cameraUI.cameraOverlayView = self.overLayView;
    UIImageView * imagePreview = ((UIImageView *)[self.overLayView viewWithTag:kTagSouche]);
    [self.cameraUI initData:imagePreview mCamera:self];

    // Scale camera preview to fill from safe-area-top to bottom of screen
    CGFloat screenHeight = [[UIScreen mainScreen] bounds].size.height;
    CGFloat screenWidth  = [[UIScreen mainScreen] bounds].size.width;
    CGFloat safeTop = [self safeTop];
    CGFloat visibleHeight = screenHeight - safeTop;
    CGFloat cameraPreviewHeight = screenWidth * 4.0 / 3.0;
    CGFloat scale = visibleHeight / cameraPreviewHeight;
    if (scale < 1.0) scale = 1.0;
    // Translate the scaled preview down so its top aligns with safe-area-top
    CGFloat translateY = safeTop / 2.0 + (visibleHeight - cameraPreviewHeight) / 2.0;
    CGAffineTransform scaleTransform = CGAffineTransformMakeScale(scale, scale);
    CGAffineTransform translateTransform = CGAffineTransformMakeTranslation(0, translateY);
    self.baseTransform = CGAffineTransformConcat(scaleTransform, translateTransform);
    self.currentZoomFactor = 1.0;
    self.cameraUI.cameraViewTransform = self.baseTransform;

    // Add a black bar covering the safe-area-top (behind status bar)
    UIView *statusBarBg = [[UIView alloc] initWithFrame:CGRectMake(0, 0, screenWidth, safeTop)];
    statusBarBg.backgroundColor = [UIColor blackColor];
    statusBarBg.tag = 98;
    [self.overLayView addSubview:statusBarBg];
    [self.overLayView sendSubviewToBack:statusBarBg];

    [controller presentViewController:self.cameraUI animated:YES completion:nil];
    return YES;
}

@end
