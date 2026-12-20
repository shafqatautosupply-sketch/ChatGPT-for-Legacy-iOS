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
///
/// webSearch uses DuckDuckGo's two no-JavaScript pages (html and lite), one as the fallback for the
/// other. Requests look like an ordinary browser session (the search form is opened first, cookies
/// are kept, Referer/Origin are sent), are spaced at least AGSearchMinGap seconds apart, and
/// identical queries are answered from a 5-minute cache. When a page answers with a block (HTTP
/// 202/403/429 or a challenge page) the other page is tried; when both block, searching pauses
/// (2 minutes, doubling up to 15) and the tool says so instead of hitting DuckDuckGo again.
@interface AGNetworkTools : NSObject

+ (NSString *)webSearch:(NSString *)query maxResults:(NSInteger)maxResults isCancelled:(BOOL (^)(void))cancelled;

+ (NSString *)downloadURL:(NSString *)urlString
                   toPath:(NSString *)path          // optional: file or existing folder, relative to the workspace
                overwrite:(BOOL)overwrite
                workspace:(NSString *)workspace
              isCancelled:(BOOL (^)(void))cancelled;

/// readWebPage tool: fetches an http(s) page (same address checks, redirect vetting and TLS as
/// downloadFile; nothing is saved) and returns it as readable text: title, headings, paragraphs, lists,
/// code blocks, and a numbered list of the links that appear in the returned part. Long pages are read
/// in parts with `offset`. HTML only (no JavaScript is run); JSON and plain text come back as they are;
/// binary files are refused with a pointer to downloadFile. The text is untrusted: the result says so.
+ (NSString *)readWebPage:(NSString *)urlString offset:(NSInteger)offset maxChars:(NSInteger)maxChars isCancelled:(BOOL (^)(void))cancelled;

+ (NSString *)cloneRepository:(NSString *)urlString
                    directory:(NSString *)directory // optional, default: the repository name
                       branch:(NSString *)branch    // optional: branch, tag or commit
                    workspace:(NSString *)workspace
                  isCancelled:(BOOL (^)(void))cancelled;

// --- Test hooks for webSearch (the app never calls these) ---

/// Points webSearch at other pages ([{name: @"html"|@"lite", url}]; nil = DuckDuckGo's), and sets the
/// spacing, the first pause after a double block, and the cookie file. Also clears all search state.
+ (void)configureSearchForTestingEndpoints:(NSArray *)endpoints minGap:(NSTimeInterval)minGap blockCooldown:(NSTimeInterval)cooldown cookieFile:(NSString *)cookieFile;

// --- Pure helpers (public so the host tests can reach them) ---

/// nil if `url` may be fetched, otherwise the reason (scheme, local/private address).
+ (NSString *)addressProblemForURL:(NSURL *)url;
/// [{title, url, snippet}] from DuckDuckGo's html results page.
+ (NSArray *)parseSearchResultsHTML:(NSString *)html;
/// Same for either of DuckDuckGo's no-JavaScript pages: kind is @"html" or @"lite".
+ (NSArray *)parseSearchResultsHTML:(NSString *)html kind:(NSString *)kind;
/// nil when the page is a normal answer (results, or a genuine "no results"); otherwise why it is
/// not usable: a block (HTTP 202/403/429, or a challenge page) or an unrecognised page.
+ (NSString *)searchProblemForStatus:(NSInteger)status html:(NSString *)html resultCount:(NSUInteger)count blocked:(BOOL *)blocked;
+ (NSString *)plainTextFromHTML:(NSString *)html;
/// Readable text of an HTML page with paragraph structure kept (headings as "# ", list items as "- ",
/// code blocks verbatim) and links marked "[n]". `links` receives [{text, url}] (marker n = index + 1;
/// only http/https, resolved against `base`); `title` the page title. Scripts, styles and the page
/// head are dropped.
+ (NSString *)readableTextFromHTML:(NSString *)html baseURL:(NSURL *)base title:(NSString **)title links:(NSArray **)links;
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
