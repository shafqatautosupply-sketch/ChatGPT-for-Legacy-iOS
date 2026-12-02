#import <UIKit/UIKit.h>

/// Settings > Agent > Tools & Permissions: every tool switch, every "ask me before" switch and the
/// master "Disable all prompts" switch, on one screen.
@interface AGToolsViewController : UITableViewController <UIAlertViewDelegate>

/// "8 of 8 on" for the Settings row, or "Prompts off" while the master switch is on.
+ (NSString *)summaryText;

@end
