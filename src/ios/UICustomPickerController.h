#import <UIKit/UIKit.h>
#import "ScoplanCamera.h"

@interface UICustomPickerController : UIImagePickerController<UIGestureRecognizerDelegate>{
    UIImageView* imageSouche;
    __weak ScoplanCamera* mCamera;
}
-(void)initData:(UIImageView*)souche mCamera:(ScoplanCamera*)mcm;
@end
