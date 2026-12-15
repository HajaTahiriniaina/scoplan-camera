#import <Cordova/CDV.h>
@class UIScoplanCamera;

@interface ScoplanCamera : CDVPlugin {
    UIScoplanCamera *mCamview;
    NSMutableArray *mpictures;
    CDVInvokedUrlCommand *mcallback;
}

- (void)takePictures:(CDVInvokedUrlCommand*)command;
- (void)pauseCamera:(CDVInvokedUrlCommand*)command;
- (void)resumeCamera:(CDVInvokedUrlCommand*)command;
- (void)closeCamera:(CDVInvokedUrlCommand*)command;
- (void)insertPicture:(NSString*)url;
- (void)setPreview:(UIImage*)img;
/** Fin de session : renvoie les photos au web (et ferme la caméra, sauf deferClose). */
- (void)dismissCam;
/** Demande d'annotation de la dernière photo : envoie l'événement « edit » au web. */
- (void)requestEdit;
@end
