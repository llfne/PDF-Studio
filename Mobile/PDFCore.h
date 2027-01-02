#import <Foundation/Foundation.h>
// Page templates come from Quartz. The optional background plan may import
// visual page content from unencrypted PDFs in the app's private work folder.
FOUNDATION_EXPORT NSString * _Nullable MIWritePDF(NSString * _Nonnull input, NSString * _Nonnull output,
                                      NSDictionary<NSString *, id> * _Nonnull settings,
                                      BOOL (NS_NOESCAPE ^ _Nonnull proceed)(int));
