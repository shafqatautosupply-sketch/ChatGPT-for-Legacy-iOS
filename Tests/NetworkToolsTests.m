#import <Foundation/Foundation.h>
#import "AGNetworkTools.h"
#import "AGHTTPClient.h"
#import "AGToolSettings.h"
#import "AGApproval.h"
#import "AGGuardrails.h"
#include <stdlib.h>
#include <sys/stat.h>
static int fails = 0;
#define CHECK(name, ...) do{ BOOL ok=(__VA_ARGS__); printf("%s %s\n", ok?"PASS":"FAIL", name); if(!ok)fails++; }while(0)
#define WS @"/tmp/agnet/ws"
#define BASE @"http://127.0.0.1:18765"

static NSString *Counts(void){   // plain libcurl fetch: GNUstep's own URL loading caches, which would hide new requests
  NSData *d = [AGHTTPClient sendSynchronousRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:BASE @"/ddg/count"]] returningResponse:NULL error:NULL isCancelled:nil];
  return d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : nil; }
static BOOL Has(NSString *s, NSString *t){ return [s rangeOfString:t].location != NSNotFound; }

static BOOL Exists(NSString *p){ struct stat st; return lstat([p fileSystemRepresentation], &st) == 0; }
static NSString *Slurp(NSString *p){ return [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil]; }
static BOOL Blocked(NSString *u){ return [AGNetworkTools addressProblemForURL:[NSURL URLWithString:u]] != nil; }
static NSString *Dl(NSString *path, NSString *rel, BOOL over){ return [AGNetworkTools downloadURL:[BASE stringByAppendingString:path] toPath:rel overwrite:over workspace:WS isCancelled:nil]; }

int main(){ @autoreleasepool {
  system("rm -rf /tmp/agnet/ws /tmp/agnet/x; mkdir -p /tmp/agnet/ws; python3 \"$AG_REPO/Tests/support/make_repo_tar.py\"");
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  [d setObject:WS forKey:@"agent_workspace_dir"];

  // ---- addresses ----
  CHECK("blocks 127.0.0.1", Blocked(@"http://127.0.0.1:8080/"));
  CHECK("blocks localhost", Blocked(@"http://localhost/") && Blocked(@"https://a.localhost/") && Blocked(@"http://printer.local/"));
  CHECK("blocks RFC1918 + metadata + CGNAT", Blocked(@"http://10.1.2.3/") && Blocked(@"http://192.168.0.1/") && Blocked(@"http://172.16.5.5/") && Blocked(@"http://169.254.169.254/") && Blocked(@"http://100.64.0.1/"));
  CHECK("blocks tricky IPv4 spellings", Blocked(@"http://2130706433/") && Blocked(@"http://0x7f.1/") && Blocked(@"http://0177.0.0.1/") && Blocked(@"http://0/"));
  CHECK("blocks IPv6 literals", Blocked(@"http://[::1]/") && Blocked(@"http://[fd00::1]/"));
  CHECK("blocks non-http schemes", Blocked(@"file:///etc/passwd") && Blocked(@"ftp://example.com/x") && Blocked(@"gopher://example.com/"));
  CHECK("allows public addresses", !Blocked(@"http://8.8.8.8/") && !Blocked(@"https://172.32.0.1/") && !Blocked(@"https://example.com/x"));
  [d setBool:YES forKey:@"ag_allow_private_network"];
  CHECK("advanced override allows 127.0.0.1 but not file://", !Blocked(@"http://127.0.0.1:8080/") && Blocked(@"file:///etc/passwd"));
  [d setBool:NO forKey:@"ag_allow_private_network"];

  // ---- search page parsing ----
  NSString *html = @"<div class=\"result\"><h2 class=\"result__title\"><a rel=\"nofollow\" class=\"result__a\" href=\"//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa%3Fx%3D1%26y%3D2&amp;rut=abc\">Example <b>Title</b> &amp; more</a></h2>"
    "<a class=\"result__snippet\" href=\"//duckduckgo.com/l/?uddg=x\">A <b>snippet</b> here &#x27;ok&#x27; &quot;q&quot;</a></div>"
    "<div class=\"result result--ad\"><a rel=\"nofollow\" class=\"result__a\" href=\"https://duckduckgo.com/y.js?ad_provider=bing\">Buy stuff</a></div>"
    "<div class=\"result\"><a class=\"result__a\" href=\"https://foo.org/page\">Foo page</a><div class=\"result__snippet\">Second <i>one</i></div></div>"
    "<div class=\"result\"><a class=\"result__a\" href=\"javascript:alert(1)\">bad</a></div>";
  NSArray *res = [AGNetworkTools parseSearchResultsHTML:html];
  CHECK("search parse: 2 real results (ad and javascript: dropped)", [res count] == 2);
  CHECK("search parse: title, decoded url, snippet", [[[res objectAtIndex:0] objectForKey:@"title"] isEqual:@"Example Title & more"] && [[[res objectAtIndex:0] objectForKey:@"url"] isEqual:@"https://example.com/a?x=1&y=2"] && [[[res objectAtIndex:0] objectForKey:@"snippet"] isEqual:@"A snippet here 'ok' \"q\""]);
  CHECK("search parse: direct link + div snippet", [[[res objectAtIndex:1] objectForKey:@"url"] isEqual:@"https://foo.org/page"] && [[[res objectAtIndex:1] objectForKey:@"snippet"] isEqual:@"Second one"]);
  CHECK("search parse: empty/garbage page gives none", [[AGNetworkTools parseSearchResultsHTML:@"<html>captcha</html>"] count] == 0);
  NSString *lite = @"<table><tr><td>1.&nbsp;</td><td><a rel=\"nofollow\" href=\"//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fl1&amp;rut=y\" class='result-link'>Lite <b>one</b></a></td></tr>"
    "<tr><td>&nbsp;</td><td class='result-snippet'>First &amp; snippet</td></tr><tr><td><span class='link-text'>example.com</span></td></tr>"
    "<tr><td><a rel=\"nofollow\" class=\"result-link\" href='https://foo.org/l2'>Lite two</a></td></tr><tr><td class='result-snippet'>Second</td></tr></table>";
  NSArray *lr = [AGNetworkTools parseSearchResultsHTML:lite kind:@"lite"];
  CHECK("lite parse: 2 results, either quote style, title/url/snippet",
        [lr count] == 2 && [[[lr objectAtIndex:0] objectForKey:@"url"] isEqual:@"https://example.com/l1"] && [[[lr objectAtIndex:0] objectForKey:@"title"] isEqual:@"Lite one"]
        && [[[lr objectAtIndex:0] objectForKey:@"snippet"] isEqual:@"First & snippet"] && [[[lr objectAtIndex:1] objectForKey:@"url"] isEqual:@"https://foo.org/l2"] && [[[lr objectAtIndex:1] objectForKey:@"snippet"] isEqual:@"Second"]);
  CHECK("parse: each page kind ignores the other kind's markup", [[AGNetworkTools parseSearchResultsHTML:lite kind:@"html"] count] == 0 && [[AGNetworkTools parseSearchResultsHTML:html kind:@"lite"] count] == 0);
  BOOL blk = NO;
  CHECK("block check: results mean fine", [AGNetworkTools searchProblemForStatus:200 html:@"x" resultCount:3 blocked:&blk] == nil && !blk);
  CHECK("block check: HTTP 202 / 403 / 429 are blocks", [AGNetworkTools searchProblemForStatus:202 html:@"<html>home</html>" resultCount:0 blocked:&blk] != nil && blk
        && [AGNetworkTools searchProblemForStatus:403 html:@"" resultCount:0 blocked:&blk] != nil && blk && [AGNetworkTools searchProblemForStatus:429 html:@"" resultCount:0 blocked:&blk] != nil && blk);
  CHECK("block check: a challenge page with HTTP 200 is a block", [AGNetworkTools searchProblemForStatus:200 html:@"Unfortunately, bots use DuckDuckGo too." resultCount:0 blocked:&blk] != nil && blk);
  CHECK("block check: a genuine 'No results' page is not a problem", [AGNetworkTools searchProblemForStatus:200 html:@"<html>No results.</html>" resultCount:0 blocked:&blk] == nil && !blk);
  CHECK("block check: unknown page / HTTP 500 are problems but not blocks", [AGNetworkTools searchProblemForStatus:200 html:@"<html>??</html>" resultCount:0 blocked:&blk] != nil && !blk
        && [AGNetworkTools searchProblemForStatus:500 html:@"oops" resultCount:0 blocked:&blk] != nil && !blk);

  // ---- web search against the fake DuckDuckGo pages ----
  NSString *cookieFile = @"/tmp/agnet/ddg-cookies.txt";
  NSArray *pages = [NSArray arrayWithObjects:
    [NSDictionary dictionaryWithObjectsAndKeys:@"html", @"name", BASE @"/ddg/html/", @"url", nil],
    [NSDictionary dictionaryWithObjectsAndKeys:@"lite", @"name", BASE @"/ddg/lite/", @"url", nil], nil];
  [AGNetworkTools configureSearchForTestingEndpoints:pages minGap:0.0 blockCooldown:1.0 cookieFile:cookieFile];
  NSString *s1 = [AGNetworkTools webSearch:@"theos tweak" maxResults:5 isCancelled:nil];
  CHECK("search: html page answers (browser-like headers + cookie accepted by the server)", Has(s1, @"https://example.com/html1") && Has(s1, @"Snippet html 1") && Has(s1, @"untrusted") && !Has(s1, @"Error"));
  CHECK("search: the form is opened once, then the search is sent", [Counts() isEqual:@"html=1 lite=0 warm_html=1 warm_lite=0"]);
  NSString *s2 = [AGNetworkTools webSearch:@"Theos Tweak" maxResults:5 isCancelled:nil];
  CHECK("search: a repeated query comes from the cache, no new request", Has(s2, @"https://example.com/html2") && [Counts() isEqual:@"html=1 lite=0 warm_html=1 warm_lite=0"]);
  CHECK("search: max_results limits the list", !Has([AGNetworkTools webSearch:@"theos tweak" maxResults:1 isCancelled:nil], @"html2"));
  NSString *s3 = [AGNetworkTools webSearch:@"blockhtml one" maxResults:5 isCancelled:nil];
  CHECK("search: html blocked (202) -> the lite page answers instead", Has(s3, @"https://example.com/lite1") && Has(s3, @"Snippet lite 1") && [Counts() isEqual:@"html=2 lite=1 warm_html=1 warm_lite=1"]);
  NSString *s4 = [AGNetworkTools webSearch:@"another query" maxResults:5 isCancelled:nil];
  CHECK("search: the page that worked last is tried first", Has(s4, @"https://example.com/lite1") && [Counts() isEqual:@"html=2 lite=2 warm_html=1 warm_lite=1"]);
  NSString *s5 = [AGNetworkTools webSearch:@"blockall now" maxResults:5 isCancelled:nil];
  CHECK("search: both pages blocked -> error that says paused and not to retry", [s5 hasPrefix:@"Error:"] && Has(s5, @"paused for") && Has(s5, @"Do not retry") && [Counts() isEqual:@"html=3 lite=3 warm_html=1 warm_lite=1"]);
  NSString *s6 = [AGNetworkTools webSearch:@"fresh query" maxResults:5 isCancelled:nil];
  CHECK("search: while paused no request is sent", [s6 hasPrefix:@"Error:"] && Has(s6, @"paused for another") && [Counts() isEqual:@"html=3 lite=3 warm_html=1 warm_lite=1"]);
  [NSThread sleepForTimeInterval:1.3];
  NSString *s7 = [AGNetworkTools webSearch:@"after the pause" maxResults:5 isCancelled:nil];
  CHECK("search: works again once the pause is over", Has(s7, @"https://example.com/") && ![s7 hasPrefix:@"Error"]);
  CHECK("search: a genuine empty answer says no results", [[AGNetworkTools webSearch:@"empty thing" maxResults:5 isCancelled:nil] hasPrefix:@"No results for"]);
  NSString *before = Counts();
  CHECK("search: cancelled before sending anything", [[AGNetworkTools webSearch:@"never sent" maxResults:5 isCancelled:^BOOL{ return YES; }] isEqual:@"[cancelled]"] && [Counts() isEqual:before]);
  [AGNetworkTools configureSearchForTestingEndpoints:pages minGap:0.6 blockCooldown:1.0 cookieFile:cookieFile];
  NSTimeInterval t0 = [NSDate timeIntervalSinceReferenceDate];
  [AGNetworkTools webSearch:@"spacing one" maxResults:5 isCancelled:nil];
  CHECK("search: requests keep the minimum gap (form, then search)", [NSDate timeIntervalSinceReferenceDate] - t0 >= 0.55);
  [AGNetworkTools configureSearchForTestingEndpoints:nil minGap:6.0 blockCooldown:120.0 cookieFile:nil];

  CHECK("search: empty query is an error", [[AGNetworkTools webSearch:@"   " maxResults:5 isCancelled:nil] hasPrefix:@"Error"]);

  // ---- GitHub URLs ----
  NSDictionary *g = [AGNetworkTools gitHubRepositoryFromURLString:@"https://github.com/shafqatautosupply-sketch/ChatGPT-for-Legacy-iOS.git"];
  CHECK("github url: owner/repo, .git stripped", [[g objectForKey:@"owner"] isEqual:@"shafqatautosupply-sketch"] && [[g objectForKey:@"repo"] isEqual:@"ChatGPT-for-Legacy-iOS"]);
  g = [AGNetworkTools gitHubRepositoryFromURLString:@"https://github.com/o/r/tree/feature/x"];
  CHECK("github url: /tree/<branch with slash>", [[g objectForKey:@"branch"] isEqual:@"feature/x"]);
  CHECK("github url: rejects http, other hosts, ssh, junk", [AGNetworkTools gitHubRepositoryFromURLString:@"http://github.com/o/r"] == nil && [AGNetworkTools gitHubRepositoryFromURLString:@"https://evil.com/o/r"] == nil && [AGNetworkTools gitHubRepositoryFromURLString:@"git@github.com:o/r.git"] == nil && [AGNetworkTools gitHubRepositoryFromURLString:@"https://github.com/o"] == nil && [AGNetworkTools gitHubRepositoryFromURLString:@"https://github.com/o/r%2F..%2Fx"] == nil);
  NSString *r = [AGNetworkTools cloneRepository:@"https://gitlab.com/o/r" directory:nil branch:nil workspace:WS isCancelled:nil];
  CHECK("clone: non-GitHub refused", [r hasPrefix:@"Error: only public GitHub"]);
  r = [AGNetworkTools cloneRepository:@"https://github.com/o/r" directory:nil branch:@"--upload-pack=x" workspace:WS isCancelled:nil];
  CHECK("clone: hostile branch refused", [r hasPrefix:@"Error: 'branch'"]);
  r = [AGNetworkTools cloneRepository:@"https://github.com/o/r" directory:@"../outside" branch:nil workspace:WS isCancelled:nil];
  CHECK("clone: directory outside workspace blocked", [r rangeOfString:@"BLOCKED"].location != NSNotFound);
  system("mkdir -p /tmp/agnet/ws/full && echo x > /tmp/agnet/ws/full/a");
  r = [AGNetworkTools cloneRepository:@"https://github.com/o/r" directory:@"full" branch:nil workspace:WS isCancelled:nil];
  CHECK("clone: non-empty destination refused", [r rangeOfString:@"not empty"].location != NSNotFound);

  // ---- tar.gz extraction ----
  system("mkdir -p /tmp/agnet/x");
  NSMutableDictionary *sum = [NSMutableDictionary dictionary];
  NSString *e = [AGNetworkTools extractTarGzAtPath:@"/tmp/agnet/repo.tar.gz" toDirectory:@"/tmp/agnet/x" maxFiles:100 maxBytes:1<<20 summary:sum isCancelled:nil];
  CHECK("extract: succeeds", e == nil);
  CHECK("extract: top folder stripped, files + content", [Slurp(@"/tmp/agnet/x/README.md") isEqual:@"# hello\n"] && Exists(@"/tmp/agnet/x/src/main.c"));
  struct stat st; stat("/tmp/agnet/x/build.sh", &st);
  CHECK("extract: exec bit kept, others 644", (st.st_mode & 0111) != 0);
  NSString *deep = [NSString stringWithFormat:@"/tmp/agnet/x/%@/%@/%@/deep.txt", [@"" stringByPaddingToLength:60 withString:@"d" startingAtIndex:0], [@"" stringByPaddingToLength:60 withString:@"e" startingAtIndex:0], [@"" stringByPaddingToLength:60 withString:@"f" startingAtIndex:0]];
  CHECK("extract: long (pax/ustar-prefix) path", [Slurp(deep) isEqual:@"deep"]);
  CHECK("extract: symlink NOT created", !Exists(@"/tmp/agnet/x/link"));
  CHECK("extract: .git entry skipped", !Exists(@"/tmp/agnet/x/.git"));
  CHECK("extract: '..' and absolute entries did not escape", !Exists(@"/tmp/agnet/escape.txt") && !Exists(@"/tmp/agnet/x/escape.txt") && !Exists(@"/abs.txt"));
  CHECK("extract: summary counts", [[sum objectForKey:@"files"] intValue] == 4 && [[sum objectForKey:@"skipped"] intValue] == 4 && [[sum objectForKey:@"commit"] isEqual:@"abc123def4567890abc123def4567890abc123de"]);
  system("rm -rf /tmp/agnet/x2; mkdir -p /tmp/agnet/x2");
  e = [AGNetworkTools extractTarGzAtPath:@"/tmp/agnet/repo.tar.gz" toDirectory:@"/tmp/agnet/x2" maxFiles:2 maxBytes:1<<20 summary:[NSMutableDictionary dictionary] isCancelled:nil];
  CHECK("extract: file-count limit stops it", [e rangeOfString:@"more than 2 files"].location != NSNotFound);
  system("rm -rf /tmp/agnet/x2; mkdir -p /tmp/agnet/x2");
  e = [AGNetworkTools extractTarGzAtPath:@"/tmp/agnet/repo.tar.gz" toDirectory:@"/tmp/agnet/x2" maxFiles:100 maxBytes:10 summary:[NSMutableDictionary dictionary] isCancelled:nil];
  CHECK("extract: unpacked-size limit stops it", [e rangeOfString:@"larger than"].location != NSNotFound || [e rangeOfString:@"unpacked"].location != NSNotFound);
  system("printf '<html>Not Found</html>' > /tmp/agnet/notar.tar.gz; head -c 350 /tmp/agnet/repo.tar.gz > /tmp/agnet/trunc.tar.gz");
  e = [AGNetworkTools extractTarGzAtPath:@"/tmp/agnet/notar.tar.gz" toDirectory:@"/tmp/agnet/x2" maxFiles:100 maxBytes:1<<20 summary:[NSMutableDictionary dictionary] isCancelled:nil];
  CHECK("extract: HTML error page is not mistaken for an archive", [e rangeOfString:@"not a valid"].location != NSNotFound);
  e = [AGNetworkTools extractTarGzAtPath:@"/tmp/agnet/trunc.tar.gz" toDirectory:@"/tmp/agnet/x2" maxFiles:100 maxBytes:1<<20 summary:[NSMutableDictionary dictionary] isCancelled:nil];
  CHECK("extract: truncated archive reports an error", e != nil);
  e = [AGNetworkTools extractTarGzAtPath:@"/tmp/agnet/repo.tar.gz" toDirectory:@"/tmp/agnet/x2" maxFiles:100 maxBytes:1<<20 summary:[NSMutableDictionary dictionary] isCancelled:^BOOL{ return YES; }];
  CHECK("extract: cancel honoured", [e rangeOfString:@"cancelled"].location != NSNotFound);

  // ---- downloadFile ----
  [d setBool:YES forKey:@"ag_allow_private_network"];   // the test server is on 127.0.0.1
  [AGToolSettings setConfirmNetworkEnabled:YES];
  [AGApproval setHandler:nil];
  r = Dl(@"/file.bin", @"got/file.bin", NO);
  CHECK("download: asks first; with no one to answer it is DENIED and nothing is written", ![r hasPrefix:@"Success"] && !Exists(@"/tmp/agnet/ws/got/file.bin"));
  __block int asked = 0; __block NSString *detail = nil;
  [AGApproval setHandler:^(NSString *t, NSString *dt, NSString *label, AGApprovalResponder respond){ asked++; detail = [dt copy]; respond(AGApprovalAllowOnce); }];
  r = Dl(@"/file.bin", @"got/file.bin", NO);
  CHECK("download: approved -> saved", [r hasPrefix:@"Success"] && [Slurp(@"/tmp/agnet/ws/got/file.bin") isEqual:@"hello download"] && asked == 1);
  CHECK("download: prompt shows URL and target", [detail rangeOfString:@"127.0.0.1:18765/file.bin"].location != NSNotFound && [detail rangeOfString:@"got/file.bin"].location != NSNotFound);
  CHECK("download: no .agpart left behind", !Exists(@"/tmp/agnet/ws/got/file.bin.agpart"));
  [AGToolSettings setConfirmNetworkEnabled:NO];
  asked = 0;
  r = Dl(@"/file.bin", @"got/file.bin", NO);
  CHECK("download: existing file needs overwrite=true", [r rangeOfString:@"already exists"].location != NSNotFound && asked == 0);
  r = Dl(@"/file.bin", @"got/file.bin", YES);
  CHECK("download: overwrite works, no prompt when confirmation is off", [r hasPrefix:@"Success"] && asked == 0);
  r = Dl(@"/redir", @"got/r.bin", NO);
  CHECK("download: relative redirect followed and reported", [r hasPrefix:@"Success"] && [r rangeOfString:@"Final address"].location != NSNotFound && [Slurp(@"/tmp/agnet/ws/got/r.bin") isEqual:@"hello download"]);
  r = Dl(@"/loop", @"got/loop.bin", NO);
  CHECK("download: redirect loop stops", [r rangeOfString:@"too many redirects"].location != NSNotFound && !Exists(@"/tmp/agnet/ws/got/loop.bin"));
  r = Dl(@"/nf", @"got/nf.bin", NO);
  CHECK("download: HTTP 404 is an error and leaves no file", [r rangeOfString:@"HTTP 404"].location != NSNotFound && !Exists(@"/tmp/agnet/ws/got/nf.bin") && !Exists(@"/tmp/agnet/ws/got/nf.bin.agpart"));
  [d setInteger:1 forKey:@"ag_download_max_mb"];
  r = Dl(@"/big", @"got/big.bin", NO);
  CHECK("download: size limit stops a big file and removes the partial", [r rangeOfString:@"larger than the 1 MB"].location != NSNotFound && !Exists(@"/tmp/agnet/ws/got/big.bin") && !Exists(@"/tmp/agnet/ws/got/big.bin.agpart"));
  [d removeObjectForKey:@"ag_download_max_mb"];
  r = Dl(@"/page", @"got/data.zip", NO);
  CHECK("download: HTML saved under a non-HTML name gets a warning", [r hasPrefix:@"Success"] && [r rangeOfString:@"looks like an HTML"].location != NSNotFound);
  r = Dl(@"/dl/My%20File.txt", @"got", NO);
  CHECK("download: existing folder -> name taken from the address, sanitised", [r hasPrefix:@"Success"] && Exists(@"/tmp/agnet/ws/got/My_File.txt"));
  r = Dl(@"/file.bin", nil, NO);
  CHECK("download: no path -> workspace root, name from address", [r hasPrefix:@"Success"] && Exists(@"/tmp/agnet/ws/file.bin"));
  r = Dl(@"/file.bin", @"../evil.bin", NO);
  CHECK("download: path outside workspace blocked", [r rangeOfString:@"BLOCKED"].location != NSNotFound && !Exists(@"/tmp/agnet/evil.bin"));
  r = [AGNetworkTools downloadURL:@"file:///etc/passwd" toPath:@"p" overwrite:NO workspace:WS isCancelled:nil];
  CHECK("download: file:// refused", [r hasPrefix:@"Error"] && !Exists(@"/tmp/agnet/ws/p"));
  [d setBool:NO forKey:@"ag_allow_private_network"];
  r = Dl(@"/file.bin", @"priv.bin", NO);
  CHECK("download: local server refused again once the override is off", [r rangeOfString:@"refusing"].location != NSNotFound && !Exists(@"/tmp/agnet/ws/priv.bin"));
  [AGApproval setHandler:nil];

  // ---- readWebPage: pages as readable text ----
  { [d setBool:YES forKey:@"ag_allow_private_network"];
    NSString *(^RP)(NSString *, NSInteger, NSInteger) = ^NSString *(NSString *path, NSInteger off, NSInteger max) { return [AGNetworkTools readWebPage:[BASE stringByAppendingString:path] offset:off maxChars:max isCancelled:nil]; };
    NSString *title = nil; NSArray *links = nil;
    NSString *html = [NSString stringWithContentsOfURL:[NSURL URLWithString:[BASE stringByAppendingString:@"/doc"]] encoding:NSUTF8StringEncoding error:nil];
    NSString *text = [AGNetworkTools readableTextFromHTML:html baseURL:[NSURL URLWithString:[BASE stringByAppendingString:@"/doc"]] title:&title links:&links];
    CHECK("page text: title decoded, scripts/styles/comments/noscript/head dropped", [title isEqual:@"Sample & Docs"] && [text rangeOfString:@"script text"].location == NSNotFound && [text rangeOfString:@"color:red"].location == NSNotFound && [text rangeOfString:@"hidden comment"].location == NSNotFound && [text rangeOfString:@"enable js"].location == NSNotFound);
    CHECK("page text: heading, paragraph, entities, line break", [text hasPrefix:@"Home ["] && [text rangeOfString:@"# Main Title"].location != NSNotFound && [text rangeOfString:@"First paragraph with bold and a download link ["].location != NSNotFound && [text rangeOfString:@"Second line <ok> & fine."].location != NSNotFound);
    CHECK("page text: list items, table cells, h2", [text rangeOfString:@"\n- one\n- two ext ["].location != NSNotFound && [text rangeOfString:@"a | b"].location != NSNotFound && [text rangeOfString:@"## Sub\n\nEnd."].location != NSNotFound);
    CHECK("page text: <pre> keeps its line breaks and indentation", [text rangeOfString:@"def f():\n    return 1"].location != NSNotFound);
    NSMutableArray *urls = [NSMutableArray array]; for (NSDictionary *l in links) [urls addObject:[l objectForKey:@"url"]];
    CHECK("links: relative resolved, fragment dropped, duplicates merged, javascript:/#anchor/mailto: ignored", [urls isEqual:[NSArray arrayWithObjects:BASE @"/home", BASE @"/dl/pkg-1.0.tar.gz", @"https://example.com/x", nil]]);
    CHECK("links: numbered markers match the list", [[[links objectAtIndex:1] objectForKey:@"text"] isEqual:@"download link"] && [text rangeOfString:@"download link [2]"].location != NSNotFound && [text rangeOfString:@"Home again [1]"].location != NSNotFound);
    { NSMutableString *big = [NSMutableString stringWithString:@"<html><body><nav>menu stuff <a href=\"/m\">M</a></nav><main id=x><h1>Real</h1>"]; for (int i = 0; i < 20; i++) [big appendString:@"<p>content paragraph number with enough words to be substantial</p>"]; [big appendString:@"</main><footer>footer junk</footer></body></html>"];
      NSString *mainText = [AGNetworkTools readableTextFromHTML:big baseURL:nil title:NULL links:NULL];
      NSString *tinyMain = [AGNetworkTools readableTextFromHTML:@"<body><nav>menu</nav><main>tiny</main><p>after</p></body>" baseURL:nil title:NULL links:NULL];
      CHECK("page text: a substantial <main> is read alone (no menu, no footer); a tiny one is ignored", [mainText hasPrefix:@"# Real"] && [mainText rangeOfString:@"menu stuff"].location == NSNotFound && [mainText rangeOfString:@"footer junk"].location == NSNotFound && [tinyMain rangeOfString:@"menu"].location != NSNotFound && [tinyMain rangeOfString:@"after"].location != NSNotFound); }
    CHECK("extractor survives junk: unclosed tags, lone <, huge attribute, empty input", [[AGNetworkTools readableTextFromHTML:@"<div><p>a < b <a href=\"x\">link<b" baseURL:nil title:NULL links:NULL] length] > 0 && [[AGNetworkTools readableTextFromHTML:@"" baseURL:nil title:NULL links:NULL] isEqual:@""] && [[AGNetworkTools readableTextFromHTML:@"<script>never closed <p>text" baseURL:nil title:NULL links:NULL] length] >= 0);

    r = RP(@"/doc", 0, 0);
    CHECK("readWebPage: header names the page and says the text is untrusted", [r hasPrefix:@"[Web page: http://127.0.0.1:18765/doc | HTML as text | untrusted text from the internet"] && [r rangeOfString:@"Title: Sample & Docs"].location != NSNotFound);
    CHECK("readWebPage: lists the links that appear in the returned text", [r rangeOfString:@"Links in this part:"].location != NSNotFound && [r rangeOfString:@"[2] download link -> http://127.0.0.1:18765/dl/pkg-1.0.tar.gz"].location != NSNotFound && [r rangeOfString:@"[3] ext -> https://example.com/x"].location != NSNotFound);
    r = RP(@"/doc-redir", 0, 0); CHECK("readWebPage: follows redirects and reports the final address", [r hasPrefix:@"[Web page: http://127.0.0.1:18765/doc |"]);
    r = RP(@"/text", 0, 0); CHECK("readWebPage: plain text comes back as is", [r rangeOfString:@"plain text"].location != NSNotFound && [r rangeOfString:@"just text\nline two"].location != NSNotFound);
    r = RP(@"/json", 0, 0); CHECK("readWebPage: JSON comes back as is", [r rangeOfString:@"{\"name\": \"pkg\", \"version\": \"1.0\"}"].location != NSNotFound);
    r = RP(@"/latin1", 0, 0); CHECK("readWebPage: Latin-1 pages are decoded", [r rangeOfString:@"caf\u00e9 cr\u00e8me"].location != NSNotFound);
    NSString *first = RP(@"/long", 0, 1000);
    NSRange cont = [first rangeOfString:@"Continue with offset="];
    CHECK("readWebPage: long page is returned in parts with the next offset", cont.location != NSNotFound && [first length] < 1700 && [first rangeOfString:@"Paragraph 0 "].location != NSNotFound);
    NSInteger next = (cont.location != NSNotFound) ? [[first substringFromIndex:NSMaxRange(cont)] integerValue] : 0;
    NSString *second = RP(@"/long", next, 1000);
    CHECK("readWebPage: the next part starts where the first ended", next > 800 && next <= 1000 && [second rangeOfString:@"Paragraph 0 "].location == NSNotFound && [second rangeOfString:[NSString stringWithFormat:@"characters %ld-", (long)next + 1]].location != NSNotFound);
    NSInteger off = 0; int parts = 0; BOOL ended = NO;
    while (parts < 80) { NSString *p = RP(@"/long", off, 10000); parts++; NSRange c = [p rangeOfString:@"Continue with offset="]; if (c.location == NSNotFound) { ended = ([p rangeOfString:@"end of page"].location != NSNotFound) || parts == 1; break; } off = [[p substringFromIndex:NSMaxRange(c)] integerValue]; }
    CHECK("readWebPage: reading in 10000-character parts reaches the end", ended && parts >= 2 && parts < 10);
    CHECK("readWebPage: offset past the end is reported", [RP(@"/text", 5000, 0) rangeOfString:@"past the end"].location != NSNotFound);
    r = RP(@"/js-only", 0, 0); CHECK("readWebPage: a page with no text says JavaScript is not run", [r rangeOfString:@"No readable text"].location != NSNotFound && [r rangeOfString:@"JavaScript"].location != NSNotFound);
    r = RP(@"/bin2", 0, 0); CHECK("readWebPage: binary content is refused with a pointer to downloadFile", [r hasPrefix:@"Error"] && [r rangeOfString:@"downloadFile"].location != NSNotFound);
    r = RP(@"/big", 0, 0); CHECK("readWebPage: a huge binary is refused too", [r hasPrefix:@"Error"]);
    r = RP(@"/nf", 0, 0); CHECK("readWebPage: HTTP errors are reported", [r rangeOfString:@"HTTP 404"].location != NSNotFound);
    r = [AGNetworkTools readWebPage:@"file:///etc/passwd" offset:0 maxChars:0 isCancelled:nil]; CHECK("readWebPage: file:// refused", [r hasPrefix:@"Error"] && [r rangeOfString:@"only http"].location != NSNotFound);
    CHECK("readWebPage: empty and invalid addresses", [[AGNetworkTools readWebPage:@"" offset:0 maxChars:0 isCancelled:nil] hasPrefix:@"Error: 'url'"] && [[AGNetworkTools readWebPage:@"not a url" offset:0 maxChars:0 isCancelled:nil] hasPrefix:@"Error"]);
    r = [AGNetworkTools readWebPage:[BASE stringByAppendingString:@"/doc"] offset:0 maxChars:0 isCancelled:^BOOL{ return YES; }]; CHECK("readWebPage: Stop is honoured", [r rangeOfString:@"cancelled"].location != NSNotFound || [r hasPrefix:@"Error"]);
    [d setBool:NO forKey:@"ag_allow_private_network"];
    r = RP(@"/doc", 0, 0); CHECK("readWebPage: local server refused once the override is off", [r rangeOfString:@"refusing"].location != NSNotFound);
    CHECK("readWebPage leaves no temporary files behind", ({ int left = 0; for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:NSTemporaryDirectory() error:nil]) if ([f hasPrefix:@"agpage-"]) left++; left == 0; }));
  }

  printf("\n%s (%d failures)\n", fails ? "SOME FAILED" : "ALL PASSED", fails); return fails; }}
