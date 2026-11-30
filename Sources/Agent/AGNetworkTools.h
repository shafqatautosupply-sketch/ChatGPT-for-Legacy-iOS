#import <Foundation/Foundation.h>

/// The three internet tools: webSearch, downloadFile, gitClone.
///
/// Rules that apply to all of them:
///  * Only http/https. Addresses on the device itself or a private network are refused (also
///    after a redirect, and also when a name resolves to one), so a prompt-injected page cannot
///    point the agent at the phone's own Web Access server or at a router.
///  * Everything the web returns is untrusted text. Search results are labelled as such.
///  * Files only land inside the workspace (AGGuardrails path jail). downloadFile and gitClone
///    ask the user first unless Settings > Tools > "Ask before downloading" is off.
///  * Every result is bounded text for the model; errors start with "Error:".
///
/// gitClone fetches a SNAPSHOT of a public GitHub repository (the tar.gz archive GitHub serves),
/// unpacked in-process with the bundled libcurl and zlib. There is no git binary and no .git
/// folder. Symlinks and any `.git` entry in the archive are skipped.
@interface AGNetworkTools : NSObject

+ (NSString *)webSearch:(NSString *)query maxResults:(NSInteger)maxResults isCancelled:(BOOL (^)(void))cancelled;

+ (NSString *)downloadURL:(NSString *)urlString
                   toPath:(NSString *)path          // optional: file or existing folder, relative to the workspace
                overwrite:(BOOL)overwrite
                workspace:(NSString *)workspace
              isCancelled:(BOOL (^)(void))cancelled;

+ (NSString *)cloneRepository:(NSString *)urlString
                    directory:(NSString *)directory // optional, default: the repository name
                       branch:(NSString *)branch    // optional: branch, tag or commit
                    workspace:(NSString *)workspace
                  isCancelled:(BOOL (^)(void))cancelled;

// --- Pure helpers (public so the host tests can reach them) ---

/// nil if `url` may be fetched, otherwise the reason (scheme, local/private address).
+ (NSString *)addressProblemForURL:(NSURL *)url;
/// [{title, url, snippet}] from DuckDuckGo's HTML results page.
+ (NSArray *)parseSearchResultsHTML:(NSString *)html;
+ (NSString *)plainTextFromHTML:(NSString *)html;
/// {owner, repo, branch?} from a github.com URL, or nil.
+ (NSDictionary *)gitHubRepositoryFromURLString:(NSString *)urlString;
/// Unpacks a .tar.gz into `directory` (must exist), dropping the first path component. Returns nil on
/// success or an error text. `summary` gets files, dirs, bytes, skipped, commit.
+ (NSString *)extractTarGzAtPath:(NSString *)archive
                     toDirectory:(NSString *)directory
                        maxFiles:(NSUInteger)maxFiles
                        maxBytes:(unsigned long long)maxBytes
                         summary:(NSMutableDictionary *)summary
                     isCancelled:(BOOL (^)(void))cancelled;

@end
