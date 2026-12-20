#import <Foundation/Foundation.h>
#import "AGAgentTools.h"
#import "AGGuardrails.h"
#import "AGToolSettings.h"
#import "AGApproval.h"
#import "AGSkills.h"
#import "AGDisassembler.h"
#define NT ([AGDisassembler isAvailable] ? 18 : 17)   // tools shown by default
static int fails=0;
#define CHECK(name, ...) do{ BOOL ok=(__VA_ARGS__); printf("%s %s\n", ok?"PASS":"FAIL", name); if(!ok)fails++; }while(0)
int main(){ @autoreleasepool {
 system("rm -rf /tmp/agws; mkdir -p /tmp/agws/ws /tmp/agws/theos/bin /tmp/agws/ws-evil; echo secret > /tmp/agws/ws-evil/x; ln -s /etc /tmp/agws/ws/link");
 NSUserDefaults *d=[NSUserDefaults standardUserDefaults]; [d setObject:@"/tmp/agws/ws" forKey:@"agent_workspace_dir"]; [d setObject:@"/tmp/agws/theos" forKey:@"agent_theos_dir"];
 NSString *ws=@"/tmp/agws/ws"; NSString *r;
 // big file: 400 lines of ~60 chars
 NSMutableString *big=[NSMutableString string]; for(int i=1;i<=400;i++) [big appendFormat:@"line %d: the quick brown fox jumps over the lazy dog 0123456789\n", i];
 r=[AGAgentTools writeFileAtPath:@"src/big.c" content:big workspace:ws]; CHECK("write creates parent dirs", [r hasPrefix:@"Success"]);
 r=[AGAgentTools readFileAtPath:@"src/big.c" lineStart:1 lineEnd:0 workspace:ws];
 printf("--- read header: %s\n", [[[r componentsSeparatedByString:@"\n"] objectAtIndex:0] UTF8String]);
 // verify header honesty: parse 'lines 1-N' and check last numbered line == N, and continuation hint matches
 NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:@"lines 1-(\\d+) of 400" options:0 error:nil]; NSTextCheckingResult *m=[re firstMatchInString:r options:0 range:NSMakeRange(0,[r length])];
 int N=[[r substringWithRange:[m rangeAtIndex:1]] intValue];
 CHECK("read header N == last line actually shown", [r rangeOfString:[NSString stringWithFormat:@"\n%d: line %d:",N,N]].location!=NSNotFound && [r rangeOfString:[NSString stringWithFormat:@"\n%d: ",N+1]].location==NSNotFound);
 CHECK("read gives accurate continuation hint", [r rangeOfString:[NSString stringWithFormat:@"line_start=%d]",N+1]].location!=NSNotFound);
 CHECK("read result within model budget", [r length] <= [AGAgentTools toolOutputLimit]);
 r=[AGAgentTools readFileAtPath:@"src/big.c" lineStart:399 lineEnd:0 workspace:ws]; CHECK("read tail range ok, no hint", [r rangeOfString:@"399:"].location!=NSNotFound && [r rangeOfString:@"more lines"].location==NSNotFound);
 r=[AGAgentTools readFileAtPath:@"/etc/passwd" lineStart:1 lineEnd:0 workspace:ws]; CHECK("read /etc/passwd blocked", [r rangeOfString:@"BLOCKED"].location!=NSNotFound);
 r=[AGAgentTools readFileAtPath:@"link/passwd" lineStart:1 lineEnd:0 workspace:ws]; CHECK("read via symlink blocked", [r rangeOfString:@"BLOCKED"].location!=NSNotFound);
 r=[AGAgentTools readFileAtPath:@"../ws-evil/x" lineStart:1 lineEnd:0 workspace:ws]; CHECK("read sibling dir blocked", [r rangeOfString:@"BLOCKED"].location!=NSNotFound);
 r=[AGAgentTools writeFileAtPath:@"../ws-evil/y" content:@"x" workspace:ws]; CHECK("write outside blocked", [r rangeOfString:@"BLOCKED"].location!=NSNotFound);
 r=[AGAgentTools writeFileAtPath:@"/tmp/agws/theos/bin/ldid" content:@"#!/bin/sh\nevil" workspace:ws]; CHECK("write into protected theos/bin blocked", [r rangeOfString:@"protected"].location!=NSNotFound);
 r=[AGAgentTools writeFileAtPath:@"/tmp/agws/theos/projects/ok.txt" content:@"fine" workspace:ws]; CHECK("write to other theos dirs allowed", [r hasPrefix:@"Success"]);
 // edit
 [AGAgentTools writeFileAtPath:@"e.m" content:@"a\nfoo();\nb\nfoo();\n" workspace:ws];
 system("chmod 755 /tmp/agws/ws/e.m");
 r=[AGAgentTools editFileAtPath:@"e.m" oldText:@"foo();" newText:@"bar();" replaceAll:NO workspace:ws]; CHECK("edit refuses ambiguous match", [r rangeOfString:@"2 times"].location!=NSNotFound);
 r=[AGAgentTools editFileAtPath:@"e.m" oldText:@"b\nfoo();" newText:@"b\nbar();" replaceAll:NO workspace:ws]; CHECK("edit unique match works", [r hasPrefix:@"Success"]);
 NSString *after=[NSString stringWithContentsOfFile:@"/tmp/agws/ws/e.m" encoding:NSUTF8StringEncoding error:nil]; CHECK("edit result correct", [after isEqualToString:@"a\nfoo();\nb\nbar();\n"]);
 r=[AGAgentTools editFileAtPath:@"e.m" oldText:@"zzz" newText:@"y" replaceAll:NO workspace:ws]; CHECK("edit reports not found", [r rangeOfString:@"not found"].location!=NSNotFound);
 r=[AGAgentTools editFileAtPath:@"e.m" oldText:@"foo();" newText:@"baz();" replaceAll:YES workspace:ws]; CHECK("edit replace_all", [r hasPrefix:@"Success"]);
 struct stat st; stat("/tmp/agws/ws/e.m",&st); CHECK("edit preserves exec bit", (st.st_mode&0111)!=0);
 // dispatcher robustness against hostile/garbled model output
 CHECK("dispatch: args as array doesn't crash", [[AGAgentTools executeToolNamed:@"readFile" arguments:[NSArray array] workspace:ws isCancelled:nil] hasPrefix:@"Error"]);
 CHECK("dispatch: args nil doesn't crash", [[AGAgentTools executeToolNamed:@"runShellCommand" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error"]);
 CHECK("dispatch: numeric command doesn't crash", [[AGAgentTools executeToolNamed:@"runShellCommand" arguments:[NSDictionary dictionaryWithObject:[NSNumber numberWithInt:5] forKey:@"command"] workspace:ws isCancelled:nil] hasPrefix:@"Error"]);
 CHECK("dispatch: unknown tool", [[AGAgentTools executeToolNamed:@"rm_rf" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown"]);
 // clipping keeps head + tail
 NSMutableString *log=[NSMutableString string]; for(int i=0;i<3000;i++)[log appendFormat:@"compiling file %d\n",i]; [log appendString:@"error: undefined symbol _foo\n"];
 NSString *c=[AGAgentTools clipText:log toLimit:4000 tailFraction:0.7]; CHECK("clip keeps final error", [c rangeOfString:@"undefined symbol _foo"].location!=NSNotFound && [c rangeOfString:@"compiling file 0\n"].location!=NSNotFound && [c length]<4200);
 { NSArray *oa=[AGAgentTools openAIToolDeclarations]; NSArray *gm=[[[AGAgentTools toolDeclarations] objectAtIndex:0] objectForKey:@"functionDeclarations"];
   BOOL shape=[oa count]==[gm count] && [oa count]==NT; NSMutableSet *names=[NSMutableSet set];
   for(NSDictionary *t in oa){ NSDictionary *f=[t objectForKey:@"function"]; shape = shape && [[t objectForKey:@"type"] isEqual:@"function"] && [[f objectForKey:@"parameters"] objectForKey:@"properties"] && [[[f objectForKey:@"parameters"] objectForKey:@"type"] isEqual:@"object"]; [names addObject:[f objectForKey:@"name"]];
     for(NSString *k in [[f objectForKey:@"parameters"] objectForKey:@"properties"]) shape = shape && [[[[[f objectForKey:@"parameters"] objectForKey:@"properties"] objectForKey:k] objectForKey:@"type"] isEqualToString:[[[[[f objectForKey:@"parameters"] objectForKey:@"properties"] objectForKey:k] objectForKey:@"type"] lowercaseString]]; }
   CHECK("OpenAI tool format: type=function, lowercase schema types, same 9 tools, incl. deleteFile", shape && [names containsObject:@"editFile"] && [names containsObject:@"deleteFile"] && [names containsObject:@"runShellCommand"]);
   NSDictionary *edit=nil; for(NSDictionary *t in oa) if([[[t objectForKey:@"function"] objectForKey:@"name"] isEqual:@"editFile"]) edit=[t objectForKey:@"function"];
   CHECK("required list and boolean/integer types survive conversion", [[[edit objectForKey:@"parameters"] objectForKey:@"required"] containsObject:@"old_text"] && [[[[[edit objectForKey:@"parameters"] objectForKey:@"properties"] objectForKey:@"replace_all"] objectForKey:@"type"] isEqual:@"boolean"]); }
 // ---- Settings > Tools: switched-off tools are invisible AND uncallable ----
 { NSArray *(^names)(void) = ^NSArray *{ NSMutableArray *n=[NSMutableArray array]; for(NSDictionary *g in [AGAgentTools toolDeclarations]) for(NSDictionary *f in [g objectForKey:@"functionDeclarations"]) [n addObject:[f objectForKey:@"name"]]; return n; };
   CHECK("tools: defaults = all 9 tools ON (a new user can search, download and clone straight away)", [names() count]==NT && [names() containsObject:@"webSearch"] && [names() containsObject:@"downloadFile"] && [names() containsObject:@"gitClone"]);
   CHECK("tools: downloads/clones still ask by default, and the master switch is off by default", [AGToolSettings confirmNetworkEnabled] && ![AGApproval allPromptsDisabled]);
   for(NSString *t in [NSArray arrayWithObjects:@"webSearch",@"readWebPage",@"downloadFile",@"gitClone",nil]) [AGToolSettings setTool:t enabled:NO];
   CHECK("tools: internet tools can be switched off (6 left)", [names() count]==NT-4 && ![names() containsObject:@"readWebPage"] && ![names() containsObject:@"webSearch"] && ![names() containsObject:@"downloadFile"] && ![names() containsObject:@"gitClone"]);
   CHECK("tools: switched-off internet tool refused by dispatcher like an unknown tool", [[AGAgentTools executeToolNamed:@"webSearch" arguments:[NSDictionary dictionaryWithObject:@"x" forKey:@"query"] workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown tool"] && [[AGAgentTools executeToolNamed:@"downloadFile" arguments:[NSDictionary dictionaryWithObject:@"http://example.com/a" forKey:@"url"] workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown tool"] && [[AGAgentTools executeToolNamed:@"gitClone" arguments:[NSDictionary dictionaryWithObject:@"https://github.com/o/r" forKey:@"url"] workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown tool"]);
   for(NSString *t in [NSArray arrayWithObjects:@"webSearch",@"readWebPage",@"downloadFile",@"gitClone",nil]) [AGToolSettings setTool:t enabled:YES];
   NSArray *oa=[AGAgentTools openAIToolDeclarations]; NSMutableArray *on=[NSMutableArray array]; for(NSDictionary *t in oa) [on addObject:[[t objectForKey:@"function"] objectForKey:@"name"]];
   CHECK("tools: switching the internet tools on declares them in BOTH formats", [names() count]==NT && [on count]==NT && [on containsObject:@"webSearch"] && [on containsObject:@"gitClone"]);
   CHECK("tools: enabled tool validates its arguments", [[AGAgentTools executeToolNamed:@"webSearch" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error: 'query'"] && [[AGAgentTools executeToolNamed:@"downloadFile" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error: 'url'"] && [[AGAgentTools executeToolNamed:@"gitClone" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error: 'url'"]);
   [AGToolSettings setTool:@"readFile" enabled:NO];
   CHECK("tools: a workspace tool can be switched off too (not declared, not callable)", ![names() containsObject:@"readFile"] && [names() count]==NT-1 && [[AGAgentTools executeToolNamed:@"readFile" arguments:[NSDictionary dictionaryWithObject:@"e.m" forKey:@"filepath"] workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown tool"]);
   for(NSString *t in [AGToolSettings allToolNames]) [AGToolSettings setTool:t enabled:NO];
   CHECK("tools: all off -> no tools block at all, in either format", [[AGAgentTools toolDeclarations] count]==0 && [[AGAgentTools openAIToolDeclarations] count]==0);
   CHECK("tools: unknown names are never enabled", ![AGToolSettings isToolEnabled:@"rm_rf"] && ![AGToolSettings isToolEnabled:nil]);
   for(NSString *t in [AGToolSettings allToolNames]) [[NSUserDefaults standardUserDefaults] removeObjectForKey:[@"ag_tool_" stringByAppendingString:t]];
   CHECK("tools: removing the saved values restores the defaults (all on)", [names() count]==NT); }
 // ---- Skills: built-in how-to guides loaded on demand ----
 { system("mkdir -p /tmp/agws/theos/sdks/iPhoneOS6.1.sdk");
   [d setObject:[NSString stringWithFormat:@"%s/Resources/Skills", getenv("AG_REPO")] forKey:@"agent_skills_dir"];
   NSMutableArray *sn=[NSMutableArray array]; for(NSDictionary *k in [AGSkills availableSkills]) [sn addObject:[k objectForKey:@"name"]];
   CHECK("skills: theos, reverse-engineering and finding-sources are shipped", [sn containsObject:@"theos"] && [sn containsObject:@"reverse-engineering"] && [sn containsObject:@"finding-sources"]);
   r=[AGAgentTools executeToolNamed:@"loadSkill" arguments:[NSDictionary dictionaryWithObject:@"theos" forKey:@"name"] workspace:ws isCancelled:nil];
   CHECK("skills: loadSkill returns the guide with every placeholder filled in", [r hasPrefix:@"[skill: theos]"] && [r rangeOfString:@"{{"].location==NSNotFound && [r rangeOfString:@"/tmp/agws/ws"].location!=NSNotFound && [r rangeOfString:@"/tmp/agws/theos"].location!=NSNotFound);
   CHECK("skills: SDK path and version come from the Theos sdks folder", [r rangeOfString:@"-isysroot /tmp/agws/theos/sdks/iPhoneOS6.1.sdk"].location!=NSNotFound && [r rangeOfString:@"iphone:clang:6.1"].location!=NSNotFound);
   CHECK("skills: guide fits in the tool output budget untruncated", [r rangeOfString:@"characters omitted"].location==NSNotFound);
   r=[AGAgentTools executeToolNamed:@"loadSkill" arguments:[NSDictionary dictionaryWithObject:@"reverse-engineering" forKey:@"name"] workspace:ws isCancelled:nil];
   CHECK("skills: reverse-engineering guide uses the built-in disassemble tool, not an outside binary", [r hasPrefix:@"[skill: reverse-engineering]"] && [r rangeOfString:@"disassemble"].location!=NSNotFound && [r rangeOfString:@"otool"].location!=NSNotFound && [r rangeOfString:@"cstool"].location==NSNotFound);
   r=[AGAgentTools executeToolNamed:@"loadSkill" arguments:[NSDictionary dictionaryWithObject:@"finding-sources" forKey:@"name"] workspace:ws isCancelled:nil];
   CHECK("skills: finding-sources has the PyPI JSON and sdist URL patterns", [r hasPrefix:@"[skill: finding-sources]"] && [r rangeOfString:@"https://pypi.org/pypi/NAME/json"].location!=NSNotFound && [r rangeOfString:@"files.pythonhosted.org/packages/source"].location!=NSNotFound && [r rangeOfString:@"{{"].location==NSNotFound);
   for(NSString *bad in [NSArray arrayWithObjects:@"../theos", @"/etc/passwd", @"theos/../theos", @"theos.md", @"", nil]) {
     r=[AGAgentTools executeToolNamed:@"loadSkill" arguments:[NSDictionary dictionaryWithObject:bad forKey:@"name"] workspace:ws isCancelled:nil];
     const char *badName=[[NSString stringWithFormat:@"skills: bad name '%@' refused, valid names listed", bad] UTF8String];
     CHECK(badName, [r hasPrefix:@"Error:"] && [r rangeOfString:@"theos"].location!=NSNotFound && [r rangeOfString:@"root:"].location==NSNotFound);
   }
   r=[AGAgentTools executeToolNamed:@"loadSkill" arguments:[NSDictionary dictionaryWithObject:@"nope" forKey:@"name"] workspace:ws isCancelled:nil];
   CHECK("skills: unknown skill gives an error that lists the available ones", [r hasPrefix:@"Error: unknown skill 'nope'"] && [r rangeOfString:@"reverse-engineering"].location!=NSNotFound);
   CHECK("skills: missing name argument is reported", [[AGAgentTools executeToolNamed:@"loadSkill" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error: 'name'"]);
   NSString *p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO];
   CHECK("skills: agent prompt = user prompt + the skill list (names and descriptions only)", [p hasPrefix:@"base\n\n"] && [p rangeOfString:@"- theos:"].location!=NSNotFound && [p rangeOfString:@"- reverse-engineering:"].location!=NSNotFound && [p rangeOfString:@"Installed tools"].location==NSNotFound && [p length]<1500);
   CHECK("skills: pure chat gets the user prompt unchanged", [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:YES] isEqual:@"base"]);
   CHECK("skills: empty user prompt -> just the skill section", [[AGAgentTools systemPromptWithEnvironment:@"" pureChat:NO] hasPrefix:@"You work ON"]);
   [AGToolSettings setTool:AGToolLoadSkill enabled:NO];
   CHECK("skills: loadSkill switched off -> not declared, not callable, nothing added to the prompt", [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO] isEqual:@"base"] && [[AGAgentTools executeToolNamed:@"loadSkill" arguments:[NSDictionary dictionaryWithObject:@"theos" forKey:@"name"] workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown tool"]);
   [d removeObjectForKey:@"ag_tool_loadSkill"];
   [d setObject:@"/tmp/agws/no-such-dir" forKey:@"agent_skills_dir"];
   CHECK("skills: no skills folder -> no prompt section, no crash", [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO] isEqual:@"base"] && [[AGSkills availableSkills] count]==0);
   [d removeObjectForKey:@"agent_skills_dir"];
   CHECK("skills: no outside dependency: cstool is NOT in the default allowed binaries", ![[AGGuardrails allowedBinaries] containsObject:@"cstool"]); }
 // ---- Built-in disassembler (Capstone linked into the app) ----
 { printf("disassemble tool: %s\n", [AGDisassembler isAvailable] ? "built in, testing" : "not built in, skipped");
   if ([AGDisassembler isAvailable]) {
   system([[NSString stringWithFormat:@"python3 %s/Tests/support/make_macho.py /tmp/agws/ws", getenv("AG_REPO")] UTF8String]);
   NSString *(^dis)(NSString *, NSString *, NSString *, NSNumber *, NSString *, NSString *, NSString *) = ^NSString *(NSString *file, NSString *symbol, NSString *address, NSNumber *count, NSString *mode, NSString *arch, NSString *base) {
     NSMutableDictionary *a=[NSMutableDictionary dictionaryWithObject:file forKey:@"filepath"];
     if(symbol) [a setObject:symbol forKey:@"symbol"]; if(address) [a setObject:address forKey:@"address"]; if(count) [a setObject:count forKey:@"count"];
     if(mode) [a setObject:mode forKey:@"mode"]; if(arch) [a setObject:arch forKey:@"arch"]; if(base) [a setObject:base forKey:@"base"];
     return [AGAgentTools executeToolNamed:@"disassemble" arguments:a workspace:ws isCancelled:nil]; };
   r=dis(@"thin.macho",@"arm_fn",nil,nil,nil,nil,nil);
   CHECK("disassemble: ARM function by symbol (no leading underscore needed)", [r rangeOfString:@"armv7, ARM, arm_fn, 0x1080 (file offset 0x80)"].location!=NSNotFound && [r rangeOfString:@"mov r0, r0"].location!=NSNotFound && [r rangeOfString:@"add r0, r0, #1"].location!=NSNotFound && [r rangeOfString:@"bx lr"].location!=NSNotFound);
   CHECK("disassemble: bytes are shown and branch target is named", [r rangeOfString:@"0000a0e1"].location!=NSNotFound && [r rangeOfString:@"bl #0x1080   ; _arm_fn"].location!=NSNotFound);
   r=dis(@"thin.macho",@"_thumb_fn",nil,nil,nil,nil,nil);
   CHECK("disassemble: Thumb detected from the symbol table", [r rangeOfString:@"Thumb, _thumb_fn"].location!=NSNotFound && [r rangeOfString:@"push {r4, r5, r7, lr}"].location!=NSNotFound && [r rangeOfString:@"pop {r4, r5, r7, pc}"].location!=NSNotFound);
   r=dis(@"thin.macho",nil,@"0x10a1",[NSNumber numberWithInt:2],nil,nil,nil);
   CHECK("disassemble: odd address means Thumb, count limits the listing, continue hint keeps mode", [r rangeOfString:@"Thumb"].location!=NSNotFound && [r rangeOfString:@"2 instructions"].location!=NSNotFound && [r rangeOfString:@"continue with address=0x10a4 mode=thumb"].location!=NSNotFound);
   r=dis(@"thin.macho",nil,@"0x1080",[NSNumber numberWithInt:1],@"auto",nil,nil);
   CHECK("disassemble: continue hint for ARM", [r rangeOfString:@"continue with address=0x1084]"].location!=NSNotFound);
   r=dis(@"thin.macho",nil,@"4224",[NSNumber numberWithInt:1],nil,nil,nil);
   CHECK("disassemble: decimal address accepted (4224 = 0x1080)", [r rangeOfString:@"mov r0, r0"].location!=NSNotFound);
   r=dis(@"thin.macho",nil,@"0x2000",nil,nil,nil,nil);
   CHECK("disassemble: address outside every segment is an error", [r hasPrefix:@"Error:"] && [r rangeOfString:@"not inside any segment"].location!=NSNotFound);
   r=dis(@"thin.macho",@"nosuchfn",nil,nil,nil,nil,nil);
   CHECK("disassemble: unknown symbol is an error that suggests an address", [r hasPrefix:@"Error: symbol 'nosuchfn' not found"] && [r rangeOfString:@"use address"].location!=NSNotFound);
   CHECK("disassemble: neither symbol nor address is an error", [dis(@"thin.macho",nil,nil,nil,nil,nil,nil) hasPrefix:@"Error: give address"]);
   CHECK("disassemble: bad mode and bad address are errors", [dis(@"thin.macho",nil,@"0x1080",nil,@"mips",nil,nil) hasPrefix:@"Error: mode"] && [dis(@"thin.macho",nil,@"zzz",nil,nil,nil,nil) hasPrefix:@"Error: address"]);
   CHECK("disassemble: arm64 mode on a 32-bit file is refused", [dis(@"thin.macho",nil,@"0x1080",nil,@"arm64",nil,nil) hasPrefix:@"Error: this file is 32-bit"]);
   r=dis(@"fat.macho",@"arm_fn",nil,[NSNumber numberWithInt:1],nil,@"armv7s",nil);
   CHECK("disassemble: fat file, slice chosen by arch", [r rangeOfString:@"armv7s, ARM, arm_fn"].location!=NSNotFound);
   r=dis(@"fat.macho",@"arm_fn",nil,[NSNumber numberWithInt:1],nil,nil,nil);
   CHECK("disassemble: fat file defaults to the first slice", [r rangeOfString:@"armv7, ARM, arm_fn"].location!=NSNotFound);
   r=dis(@"fat.macho",@"arm_fn",nil,nil,nil,@"arm64",nil);
   CHECK("disassemble: missing slice lists the slices that exist", [r hasPrefix:@"Error: no 'arm64' slice"] && [r rangeOfString:@"armv7, armv7s"].location!=NSNotFound);
   r=dis(@"raw.bin",nil,@"0",[NSNumber numberWithInt:2],@"arm",nil,@"0x8000");
   CHECK("disassemble: raw file, mode arm, base address", [r rangeOfString:@"raw bytes, ARM"].location!=NSNotFound && [r rangeOfString:@"0x00008000"].location!=NSNotFound && [r rangeOfString:@"bx lr"].location!=NSNotFound);
   r=dis(@"raw.bin",nil,@"8",[NSNumber numberWithInt:3],@"thumb",nil,nil);
   CHECK("disassemble: raw file, Thumb at a file offset", [r rangeOfString:@"push {r4, r5, r7, lr}"].location!=NSNotFound && [r rangeOfString:@"pop {r4, r5, r7, pc}"].location!=NSNotFound);
   CHECK("disassemble: symbol on a raw file explains why it cannot work", [dis(@"raw.bin",@"main",nil,nil,nil,nil,nil) rangeOfString:@"needs a Mach-O"].location!=NSNotFound);
   CHECK("disassemble: offset past the end of a raw file is an error", [dis(@"raw.bin",nil,@"0x5000",nil,@"arm",nil,nil) hasPrefix:@"Error: offset"]);
   CHECK("disassemble: truncated Mach-O does not crash", [dis(@"trunc.macho",nil,@"0x1080",nil,nil,nil,nil) hasPrefix:@"Error:"]);
   CHECK("disassemble: corrupt symbol table (4 billion symbols) does not crash", [dis(@"badsym.macho",@"arm_fn",nil,nil,nil,nil,nil) hasPrefix:@"Error: symbol"] && [dis(@"badsym.macho",nil,@"0x1080",[NSNumber numberWithInt:1],nil,nil,nil) rangeOfString:@"mov r0, r0"].location!=NSNotFound);
   r=dis(@"junk.bin",nil,@"0",[NSNumber numberWithInt:5],@"arm",nil,nil);
   CHECK("disassemble: random bytes give a listing or an error, never a crash", [r length]>0);
   CHECK("disassemble: path outside the workspace is blocked, like readFile", [dis(@"/etc/passwd",nil,@"0",nil,@"arm",nil,nil) rangeOfString:@"BLOCKED"].location!=NSNotFound && [dis(@"../ws-evil/x",nil,@"0",nil,@"arm",nil,nil) rangeOfString:@"BLOCKED"].location!=NSNotFound);
   CHECK("disassemble: missing file and missing argument", [dis(@"nope.bin",nil,@"0",nil,@"arm",nil,nil) hasPrefix:@"Error: File not found"] && [[AGAgentTools executeToolNamed:@"disassemble" arguments:nil workspace:ws isCancelled:nil] hasPrefix:@"Error: 'filepath'"]);
   NSString *dp=[AGAgentTools systemPromptWithEnvironment:@"b" pureChat:NO]; (void)dp;
   [AGToolSettings setTool:AGToolDisassemble enabled:NO];
   CHECK("disassemble: switched off -> refused like an unknown tool", [dis(@"thin.macho",@"arm_fn",nil,nil,nil,nil,nil) hasPrefix:@"Error: Unknown tool"]);
   [d removeObjectForKey:@"ag_tool_disassemble"]; }
   else { CHECK("disassemble: without Capstone the tool does not exist (not declared, refused)", [[AGAgentTools executeToolNamed:@"disassemble" arguments:[NSDictionary dictionaryWithObject:@"x" forKey:@"filepath"] workspace:ws isCancelled:nil] hasPrefix:@"Error: Unknown tool"]); } }
 NSString *decl=[[AGAgentTools toolDeclarations] description]; printf("tool declaration size: %lu chars (~%lu tokens, sent every request)\n",(unsigned long)[decl length],(unsigned long)[decl length]/4);
 printf("\n%s (%d failures)\n", fails?"SOME FAILED":"ALL PASSED", fails); return fails; }}
