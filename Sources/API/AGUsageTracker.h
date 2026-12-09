#import <Foundation/Foundation.h>

/// Counts the requests sent to the model API and the tokens it reports, for the Token Usage panel.
/// Requests are counted per HTTP attempt (retries after a 429 or a 5xx count too), because that is
/// what a provider's requests-per-minute limit counts. Thread-safe. Totals survive app restarts
/// until reset; the per-minute window and the recent list only live while the app runs.
@interface AGUsageTracker : NSObject

/// One HTTP attempt is about to be sent.
+ (void)noteRequestSent;
/// The attempt finished. `status` is the HTTP status, or 0 when nothing came back (network error).
+ (void)noteAttemptFinishedWithStatus:(NSInteger)status;
/// A successful answer with the token counts the API reported (keys: prompt, cached, output, thoughts).
+ (void)noteUsage:(NSDictionary *)usage;

/// Keys: requestsLastMinute, requestsLast5Minutes, peakPerMinute (NSNumber ints),
/// requests, responses, rateLimited, failed, prompt, cached, output, thoughts (NSNumber, since `since`),
/// since (NSDate), recent (NSArray, newest first, of {time NSDate, prompt, cached, output, thoughts}).
+ (NSDictionary *)snapshot;
+ (void)reset;

@end
