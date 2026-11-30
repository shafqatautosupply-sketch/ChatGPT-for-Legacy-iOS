#import <UIKit/UIKit.h>

/// Settings > Tools: one switch per model-facing tool (see AGToolSettings). A tool that is
/// switched off is not shown to the model and cannot be called.
@interface AGToolsViewController : UITableViewController

/// "5 of 8 on", for the row in Settings.
+ (NSString *)summaryText;

@end
