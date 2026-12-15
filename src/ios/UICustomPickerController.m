//
//  UICustomPickerController.m
//  My happy client
//
//  Created by Adriela on 30/01/2020.
//
#import "UICustomPickerController.h"

@implementation UICustomPickerController

- (BOOL)prefersStatusBarHidden {
    return NO;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

-(void)initData:(UIImageView*)souche mCamera:(ScoplanCamera*)mcm{
    imageSouche = souche;
    mCamera = mcm;
    // Toucher la miniature = annoter la dernière photo (éditeur web, comme le bouton crayon).
    UITapGestureRecognizer *tapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(soucheTapped:)];
    tapGesture.numberOfTapsRequired = 1;
    imageSouche.userInteractionEnabled = YES;
    [tapGesture setDelegate:self];
    [imageSouche addGestureRecognizer:tapGesture];
}

- (void)soucheTapped:(id)sender {
    [mCamera requestEdit];
}
@end
