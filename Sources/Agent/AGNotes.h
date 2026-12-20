#import <Foundation/Foundation.h>

/// A scratch pad for ONE chat. The model writes the facts it must not forget (decisions, paths,
/// versions, what worked, what failed) with the notes tool; the notes are put back into the system
/// prompt on every turn, so they survive when the token saver trims old messages. They belong to the
/// conversation: a new chat starts empty, and deleting a chat deletes its notes.
///
/// Small on purpose (1500 characters, about 400 tokens): when the pad is full the model has to
/// shorten it. The notes are the model's own words, so the prompt labels them as facts, never as
/// orders. Stored as one text file per chat under Library/LegacyChatApp/Notes (override with the
/// `agent_notes_dir` default). Foundation-only.
@interface AGNotes : NSObject

/// The chat the CURRENT THREAD's agent run belongs to (kept per thread, so a run that was cancelled
/// cannot write into the chat that replaced it). nil clears it. Set by AGChatClient at the start of a run.
+ (void)setActiveConversationID:(NSString *)identifier;
+ (NSString *)activeConversationID;

+ (NSUInteger)maxChars;

/// The notes of a chat, or nil when there are none.
+ (NSString *)notesForConversation:(NSString *)identifier;

/// The notes tool. action: add, replace, clear or read. Returns text for the model ("Error: ..." on failure).
+ (NSString *)applyAction:(NSString *)action text:(NSString *)text;

/// For the system prompt: the active chat's notes, or nil when empty.
+ (NSString *)promptSection;

+ (void)deleteNotesForConversation:(NSString *)identifier;

@end
