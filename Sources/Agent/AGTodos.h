#import <Foundation/Foundation.h>

/// The model's task list (todos tool): a plan it keeps up to date while it works. The whole list is
/// replaced on every call. The current list is also put back into the system prompt, so the plan
/// survives when old messages are trimmed. Held in memory only. Foundation-only.
@interface AGTodos : NSObject

/// `items`: array of {content, status} with status pending, in_progress or completed.
/// Returns the formatted list, or a line starting "Error:".
+ (NSString *)updateWithItems:(id)items;

/// The list as text, or nil when it is empty.
+ (NSString *)currentList;

/// Prompt text for the system prompt: the current list, or nil when empty.
+ (NSString *)promptSection;

+ (void)reset;

@end
