#import "AGShellRunner.h"
#import "AGGuardrails.h"
#import "AGPathJail.h"
#import "AGApproval.h"
#import "AGSandbox.h"
#import "AGAgentTools.h"

#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <glob.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <sys/select.h>
#include <sys/time.h>
#include <pthread.h>

/// Detached helper: reaps a child that SIGKILL could not remove, so it never lingers as a zombie.
static void *AGReapThread(void *arg) { int status = 0; waitpid((pid_t)(intptr_t)arg, &status, 0); return NULL; }

NSString * const AGShellRunnerTimeoutKey = @"AGShellRunnerTimeout";
NSString * const AGShellRunnerOutputSinkKey = @"AGShellRunnerOutputSink";

static const NSUInteger AGMaxLineLength = 8000;
static const NSUInteger AGMaxCommandsPerLine = 12;
static const NSUInteger AGMaxGlobMatches = 500;
static const size_t AGHeadKeep = 65536;
static const size_t AGTailWindow = 131072;
static const size_t AGTailKeep = 65536;

#pragma mark - Error digest

// Collects compiler / linker / make errors as the output streams in, so they survive the
// head+tail capture and the later clipping of long build logs. Plain C, no allocations while feeding.
#define AG_DIGEST_BYTES 3000
#define AG_DIGEST_LINE  300
#define AG_DIGEST_SEEN  256

typedef struct {
	char line[1024];            // current line; anything past this is ignored
	size_t lineLength;
	int escape;                 // 0 none, 1 after ESC, 2 inside ESC[...
	int inSymbols;              // indented lines under "Undefined symbols" / "duplicate symbol"
	int full;                   // budget reached: only count from here on, so the order stays true
	size_t budget, used;
	unsigned long more, seenCount;
	unsigned long seen[AG_DIGEST_SEEN];
	char text[AG_DIGEST_BYTES + 1];
} AGDigest;

static void AGDigestAdd(AGDigest *d, const char *line, int unique) {
	if (unique) {               // the same header error repeats for every file that includes it
		unsigned long hash = 5381;
		for (const char *c = line; *c; c++) hash = hash * 33 + (unsigned char)*c;
		for (unsigned long i = 0; i < d->seenCount; i++) if (d->seen[i] == hash) return;
		if (d->seenCount < AG_DIGEST_SEEN) d->seen[d->seenCount++] = hash;
	}
	size_t length = strlen(line);
	if (length > AG_DIGEST_LINE) {
		length = AG_DIGEST_LINE;
		while (length > 0 && ((unsigned char)line[length] & 0xC0) == 0x80) length--;   // not inside a UTF-8 character
	}
	if (d->full || d->used + length + 1 > d->budget) { d->full = 1; d->more++; return; }
	memcpy(d->text + d->used, line, length);
	d->used += length;
	d->text[d->used++] = '\n';
	d->text[d->used] = '\0';
}

static void AGDigestEndLine(AGDigest *d) {
	d->line[d->lineLength] = '\0';
	d->lineLength = 0;
	const char *line = d->line;
	if (line[0] == ' ' || line[0] == '\t') {   // indented: source snippets, carets, or linker symbol detail
		if (d->inSymbols) AGDigestAdd(d, line, 0);
		return;
	}
	d->inSymbols = 0;
	if (strncmp(line, "Undefined symbols", 17) == 0 || strncmp(line, "duplicate symbol", 16) == 0) {
		d->inSymbols = 1;
		AGDigestAdd(d, line, 0);
		return;
	}
	if (strstr(line, ": error: ") || strstr(line, ": fatal error: ") || strncmp(line, "error: ", 7) == 0 ||
		strncmp(line, "fatal error: ", 13) == 0 || strncmp(line, "==> Error", 9) == 0 ||
		(strncmp(line, "ld: ", 4) == 0 && strncmp(line, "ld: warning", 11) != 0) ||
		(strncmp(line, "make", 4) == 0 && strstr(line, "*** "))) {
		AGDigestAdd(d, line, 1);
	}
}

static void AGDigestFeed(AGDigest *d, const char *bytes, size_t count) {
	for (size_t i = 0; i < count; i++) {
		unsigned char c = (unsigned char)bytes[i];
		if (d->escape == 1) { d->escape = (c == '[') ? 2 : 0; continue; }          // strip color codes
		if (d->escape == 2) { if (c >= 0x40 && c <= 0x7E) d->escape = 0; continue; }
		if (c == 0x1B) { d->escape = 1; continue; }
		if (c == '\n') AGDigestEndLine(d);
		else if (c != '\r' && c != '\0' && d->lineLength < sizeof(d->line) - 1) d->line[d->lineLength++] = (char)c;
	}
}

static NSString *AGSyntaxHelp(NSString *what) {
	return [NSString stringWithFormat:@"[GUARDRAIL] Unsupported shell syntax: %@. Only simple commands joined by && are supported (plus the cd and pwd builtins). Run one command per call, use the writeFile/editFile tools instead of redirects, and use quotes for arguments with spaces.", what];
}

@implementation AGShellRunner

#pragma mark - Tokenizer

+ (NSArray *)parseCommandLine:(NSString *)line error:(NSString **)error {
	if ([line length] == 0 || [[line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) {
		if (error) *error = @"Command rejected: No command provided";
		return nil;
	}
	if ([line length] > AGMaxLineLength) {
		if (error) *error = @"Command rejected: command line too long";
		return nil;
	}

	NSMutableArray *commands = [NSMutableArray array];
	NSMutableArray *tokens = [NSMutableArray array];
	NSMutableString *current = [NSMutableString string];
	BOOL inToken = NO, hasGlob = NO;
	NSUInteger length = [line length];

	for (NSUInteger i = 0; i < length; i++) {
		unichar c = [line characterAtIndex:i];

		if (c == ' ' || c == '\t') {
			if (inToken) {
				[tokens addObject:[NSDictionary dictionaryWithObjectsAndKeys:[[current copy] autorelease], @"s", [NSNumber numberWithBool:hasGlob], @"glob", nil]];
				[current setString:@""]; inToken = NO; hasGlob = NO;
			}
			continue;
		}
		if (c == '\n' || c == '\r') {
			if (error) *error = AGSyntaxHelp(@"line breaks outside quotes (this would run several commands)");
			return nil;
		}
		if (c == '\'') {
			NSRange close = [line rangeOfString:@"'" options:0 range:NSMakeRange(i + 1, length - i - 1)];
			if (close.location == NSNotFound) { if (error) *error = AGSyntaxHelp(@"unterminated single quote"); return nil; }
			[current appendString:[line substringWithRange:NSMakeRange(i + 1, close.location - i - 1)]];
			inToken = YES; i = close.location;
			continue;
		}
		if (c == '"') {
			NSUInteger j = i + 1; BOOL closed = NO;
			while (j < length) {
				unichar d = [line characterAtIndex:j];
				if (d == '\\' && j + 1 < length) {
					unichar e = [line characterAtIndex:j + 1];
					if (e == '"' || e == '\\' || e == '$' || e == '`') { [current appendFormat:@"%C", e]; j += 2; continue; }
					[current appendString:@"\\"]; j++; continue;
				}
				if (d == '"') { closed = YES; break; }
				[current appendFormat:@"%C", d]; j++;
			}
			if (!closed) { if (error) *error = AGSyntaxHelp(@"unterminated double quote"); return nil; }
			inToken = YES; i = j;
			continue;
		}
		if (c == '\\') {
			if (i + 1 >= length) { if (error) *error = AGSyntaxHelp(@"trailing backslash"); return nil; }
			[current appendFormat:@"%C", [line characterAtIndex:i + 1]];
			inToken = YES; i++;
			continue;
		}
		if (c == '&') {
			if (i + 1 < length && [line characterAtIndex:i + 1] == '&') {
				if (inToken) {
					[tokens addObject:[NSDictionary dictionaryWithObjectsAndKeys:[[current copy] autorelease], @"s", [NSNumber numberWithBool:hasGlob], @"glob", nil]];
					[current setString:@""]; inToken = NO; hasGlob = NO;
				}
				if ([tokens count] == 0) { if (error) *error = AGSyntaxHelp(@"'&&' with no command before it"); return nil; }
				[commands addObject:[NSArray arrayWithArray:tokens]]; [tokens removeAllObjects];
				i++;
				continue;
			}
			if (error) *error = AGSyntaxHelp(@"'&' (background jobs)");
			return nil;
		}
		if (c == ';' || c == '|' || c == '<' || c == '>' || c == '(' || c == ')' || c == '`' || c == '$') {
			NSString *what = (c == '|') ? @"'|' pipes / '||'" :
				(c == ';') ? @"';' command separators" :
				(c == '<' || c == '>') ? @"'<' '>' redirection" :
				(c == '$' || c == '`') ? @"'$' / backtick expansion (quote the character if you need it literally)" :
				@"parentheses / subshells";
			if (error) *error = AGSyntaxHelp(what);
			return nil;
		}
		if (c == '*' || c == '?' || c == '[') hasGlob = YES;
		[current appendFormat:@"%C", c];
		inToken = YES;
	}

	if (inToken) {
		[tokens addObject:[NSDictionary dictionaryWithObjectsAndKeys:[[current copy] autorelease], @"s", [NSNumber numberWithBool:hasGlob], @"glob", nil]];
	}
	if ([tokens count] == 0) {
		if (error) *error = AGSyntaxHelp(@"trailing '&&' with no command after it");
		return nil;
	}
	[commands addObject:[NSArray arrayWithArray:tokens]];
	if ([commands count] > AGMaxCommandsPerLine) {
		if (error) *error = @"[GUARDRAIL] Too many chained commands in one call.";
		return nil;
	}
	return commands;
}

#pragma mark - Globbing

static NSString *AGGlobEscape(NSString *s) {
	NSMutableString *out = [NSMutableString string];
	for (NSUInteger i = 0; i < [s length]; i++) {
		unichar c = [s characterAtIndex:i];
		if (c == '*' || c == '?' || c == '[' || c == '\\') [out appendString:@"\\"];
		[out appendFormat:@"%C", c];
	}
	return out;
}

+ (NSArray *)expandGlob:(NSString *)pattern cwd:(NSString *)cwd error:(NSString **)error {
	// Authorise the wildcard-free directory part BEFORE globbing, so patterns cannot be used to
	// enumerate (or crawl) protected directories. Matches are still validated per argument later.
	NSRange meta = [pattern rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"*?["]];
	if (meta.location != NSNotFound && meta.location > 0) {
		NSRange slash = [pattern rangeOfString:@"/" options:NSBackwardsSearch range:NSMakeRange(0, meta.location)];
		if (slash.location != NSNotFound) {
			NSString *dir = (slash.location == 0) ? @"/" : [pattern substringToIndex:slash.location];
			NSString *reason = nil;
			if ([AGGuardrails authorizePath:dir relativeTo:cwd forWrite:NO reason:&reason] == nil) {
				if (error) *error = [NSString stringWithFormat:@"[GUARDRAIL TRIGGERED] %@", reason];
				return nil;
			}
		}
	}

	BOOL absolute = [pattern hasPrefix:@"/"];
	NSString *prefix = [AGGlobEscape(cwd) stringByAppendingString:@"/"];
	NSString *full = absolute ? pattern : [prefix stringByAppendingString:pattern];

	glob_t g;
	memset(&g, 0, sizeof(g));
	int rc = glob([full fileSystemRepresentation], 0, NULL, &g);
	NSMutableArray *results = [NSMutableArray array];
	if (rc == 0) {
		if (g.gl_pathc > AGMaxGlobMatches) {
			globfree(&g);
			if (error) *error = [NSString stringWithFormat:@"[GUARDRAIL] Pattern '%@' matches more than %lu files; narrow it.", pattern, (unsigned long)AGMaxGlobMatches];
			return nil;
		}
		NSString *strip = [cwd stringByAppendingString:@"/"];
		for (size_t i = 0; i < g.gl_pathc; i++) {
			NSString *path = [NSString stringWithUTF8String:g.gl_pathv[i]];
			if (path == nil) continue;
			if (!absolute && [path hasPrefix:strip]) path = [path substringFromIndex:[strip length]];
			[results addObject:path];
		}
	}
	globfree(&g);
	// Like sh: a pattern that matches nothing stays literal.
	if ([results count] == 0) [results addObject:pattern];
	return results;
}

#pragma mark - Rate limit

+ (BOOL)velocityAllowed {
	static NSMutableArray *stamps = nil;
	@synchronized(self) {
		if (stamps == nil) stamps = [[NSMutableArray alloc] init];
		NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
		NSMutableArray *fresh = [NSMutableArray array];
		for (NSNumber *t in stamps) if (now - [t doubleValue] < 60.0) [fresh addObject:t];
		[stamps setArray:fresh];
		if ([stamps count] >= 60) return NO;
		[stamps addObject:[NSNumber numberWithDouble:now]];
	}
	return YES;
}

#pragma mark - Environment

/// Expands $NAME and ${NAME} from `env` (what earlier export lines and the defaults set).
/// Unknown names expand to "". Nothing is executed: no $(...), no backticks.
static NSString *AGExpandVariables(NSString *value, NSDictionary *env) {
	if ([value rangeOfString:@"$"].location == NSNotFound) return value;
	NSMutableString *out = [NSMutableString string];
	NSUInteger length = [value length];
	NSCharacterSet *nameChars = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
	for (NSUInteger i = 0; i < length; i++) {
		unichar c = [value characterAtIndex:i];
		if (c != '$' || i + 1 >= length) { [out appendFormat:@"%C", c]; continue; }
		unichar next = [value characterAtIndex:i + 1];
		NSString *name = nil;
		if (next == '{') {
			NSRange close = [value rangeOfString:@"}" options:0 range:NSMakeRange(i + 2, length - i - 2)];
			if (close.location == NSNotFound) { [out appendFormat:@"%C", c]; continue; }
			name = [value substringWithRange:NSMakeRange(i + 2, close.location - i - 2)];
			i = close.location;
		} else if ([nameChars characterIsMember:next] && !(next >= '0' && next <= '9')) {
			NSUInteger j = i + 1;
			while (j < length && [nameChars characterIsMember:[value characterAtIndex:j]]) j++;
			name = [value substringWithRange:NSMakeRange(i + 1, j - i - 1)];
			i = j - 1;
		} else { [out appendFormat:@"%C", c]; continue; }
		NSString *replacement = [env objectForKey:name];
		if (replacement != nil) [out appendString:replacement];
	}
	return out;
}

+ (NSArray *)environmentForWorkspace:(NSString *)workspace {
	NSMutableDictionary *env = [NSMutableDictionary dictionary];
	[env setObject:[[AGGuardrails execSearchPath] componentsJoinedByString:@":"] forKey:@"PATH"];
	[env setObject:workspace forKey:@"HOME"];
	[env setObject:@"en_US.UTF-8" forKey:@"LANG"];
	[env setObject:@"dumb" forKey:@"TERM"];
	[env setObject:[AGGuardrails theosDirectory] forKey:@"THEOS"];

	// Settings > Pre-Execution Commands used to be pasted in front of a shell
	// command. Without a shell we honour the only form people use: `export K=V`.
	NSArray *pre = [[NSUserDefaults standardUserDefaults] arrayForKey:@"agent_pre_execution_commands"];
	if (pre == nil) pre = [AGGuardrails defaultPreExecutionCommands];
	for (id item in pre) {
		if (![item isKindOfClass:[NSString class]]) continue;
		NSString *s = [item stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([s hasPrefix:@"export "]) s = [s substringFromIndex:7];
		NSRange eq = [s rangeOfString:@"="];
		if (eq.location == NSNotFound || eq.location == 0) continue;
		NSString *key = [s substringToIndex:eq.location];
		NSString *value = [s substringFromIndex:eq.location + 1];
		BOOL singleQuoted = ([value length] >= 2 && [value hasPrefix:@"'"] && [value hasSuffix:@"'"]);
		BOOL doubleQuoted = ([value length] >= 2 && [value hasPrefix:@"\""] && [value hasSuffix:@"\""]);
		if (singleQuoted || doubleQuoted) value = [value substringWithRange:NSMakeRange(1, [value length] - 2)];
		// Like a shell: $PATH / ${THEOS} are expanded unless the value is in single quotes.
		// Without this, "export PATH=$PATH:/var/mobile/theos/bin" made PATH the literal text
		// "$PATH:/var/mobile/theos/bin" and `make` could no longer find sh, clang, ldid...
		if (!singleQuoted) value = AGExpandVariables(value, env);
		NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"] invertedSet];
		if ([key rangeOfCharacterFromSet:bad].location != NSNotFound) continue;
		[env setObject:value forKey:key];
	}

	NSMutableArray *list = [NSMutableArray array];
	for (NSString *key in env) [list addObject:[NSString stringWithFormat:@"%@=%@", key, [env objectForKey:key]]];
	return list;
}

#pragma mark - Process execution

static char **AGCStringArray(NSArray *strings) {
	char **array = (char **)calloc([strings count] + 1, sizeof(char *));
	for (NSUInteger i = 0; i < [strings count]; i++) array[i] = strdup([[strings objectAtIndex:i] UTF8String] ?: "");
	return array;
}
static void AGFreeCStringArray(char **array) {
	if (array == NULL) return;
	for (char **p = array; *p != NULL; p++) free(*p);
	free(array);
}

+ (NSString *)executeBinary:(NSString *)path
                       argv:(NSArray *)argv
                        cwd:(NSString *)cwd
                        env:(NSArray *)env
            sandboxProfile:(NSString *)sandboxProfile
                    timeout:(NSTimeInterval)timeout
                isCancelled:(BOOL (^)(void))cancelled
                   exitCode:(int *)exitCodeOut
                     digest:(AGDigest *)digest {
	int pipeFds[2];
	if (pipe(pipeFds) != 0) { *exitCodeOut = 127; return @"Error: could not create pipe."; }
	int devNull = open("/dev/null", O_RDONLY);

	// Exec handshake: this pipe's write end is close-on-exec, so the parent sees EOF as soon as the
	// child has exec'd (or died). A child that hangs BEFORE exec (e.g. inside sandbox_init after a
	// fork() of a multi-threaded app) never closes it, and the parent can give up after a few seconds.
	int execPipe[2] = { -1, -1 };
	if (pipe(execPipe) == 0) {
		fcntl(execPipe[0], F_SETFD, FD_CLOEXEC);
		fcntl(execPipe[1], F_SETFD, FD_CLOEXEC);
	} else {
		execPipe[0] = execPipe[1] = -1;
	}

	// Everything the child needs is prepared BEFORE fork(): after fork only
	// async-signal-safe calls are legal in a multi-threaded process.
	char *cPath = strdup([path fileSystemRepresentation]);
	char *cCwd = strdup([cwd fileSystemRepresentation]);
	char **cArgv = AGCStringArray(argv);
	char **cEnv = AGCStringArray(env);

	// Sandbox: the function pointer and the profile text are prepared here, not in the child.
	char *cProfile = NULL;
	AGSandboxInitFn sandboxInit = NULL;
	if (sandboxProfile != nil) {
		sandboxInit = [AGSandbox initFunction];
		if (sandboxInit == NULL) {
			close(pipeFds[0]); close(pipeFds[1]); if (devNull >= 0) close(devNull);
			if (execPipe[0] >= 0) { close(execPipe[0]); close(execPipe[1]); }
			free(cPath); free(cCwd); AGFreeCStringArray(cArgv); AGFreeCStringArray(cEnv);
			*exitCodeOut = AGSandboxFailExit;
			return @"[GUARDRAIL] The sandbox could not be applied; the command was not run.";
		}
		cProfile = strdup([sandboxProfile UTF8String]);
	}
	int maxFd = getdtablesize();
	if (maxFd > 4096) maxFd = 4096;

	pid_t pid = fork();
	if (pid == 0) {
		setpgid(0, 0);
		if (chdir(cCwd) != 0) _exit(126);
		if (devNull >= 0) dup2(devNull, 0);
		dup2(pipeFds[1], 1);
		dup2(pipeFds[1], 2);
		// Do not hand the app's other descriptors (sockets, open files) to the command.
		for (int fd = 3; fd < maxFd; fd++) { if (fd != execPipe[1]) close(fd); }
		if (cProfile != NULL) {
			char *sandboxError = NULL;
			if (sandboxInit(cProfile, 0, &sandboxError) != 0) _exit(AGSandboxFailExit);
		}
		execve(cPath, cArgv, cEnv);
		_exit(127);
	}

	close(pipeFds[1]);
	if (execPipe[1] >= 0) close(execPipe[1]);
	if (devNull >= 0) close(devNull);
	free(cPath); free(cCwd); free(cProfile); AGFreeCStringArray(cArgv); AGFreeCStringArray(cEnv);

	if (pid < 0) { close(pipeFds[0]); if (execPipe[0] >= 0) close(execPipe[0]); *exitCodeOut = 127; return @"Error: could not start process."; }
	setpgid(pid, pid); // also from the parent, to close the race with the child

	NSMutableData *head = [NSMutableData data];
	NSMutableData *tail = [NSMutableData data];
	unsigned long long dropped = 0;
	BOOL timedOut = NO, wasCancelled = NO, eof = NO, setupHung = NO, unkillable = NO;
	NSTimeInterval deadline = [NSDate timeIntervalSinceReferenceDate] + timeout;
	char buffer[4096];
	void (^outputSink)(const char *, size_t) = NULL;
	NSValue *sinkValue = [[[NSThread currentThread] threadDictionary] objectForKey:AGShellRunnerOutputSinkKey];
	if ([sinkValue isKindOfClass:[NSValue class]]) outputSink = (void (^)(const char *, size_t))[sinkValue pointerValue];

	if (execPipe[0] >= 0) {
		NSTimeInterval startDeadline = [NSDate timeIntervalSinceReferenceDate] + 15.0;
		for (;;) {
			fd_set startSet; FD_ZERO(&startSet); FD_SET(execPipe[0], &startSet);
			struct timeval stv; stv.tv_sec = 0; stv.tv_usec = 100000;
			int sr = select(execPipe[0] + 1, &startSet, NULL, NULL, &stv);
			if (sr > 0) break;                              // EOF: exec happened (or the child died)
			if (sr < 0 && errno != EINTR) break;
			if (cancelled != nil && cancelled()) { wasCancelled = YES; break; }
			if ([NSDate timeIntervalSinceReferenceDate] > startDeadline) { setupHung = YES; break; }
		}
		close(execPipe[0]);
	}

	while (!eof && !setupHung && !wasCancelled) {
		if (cancelled != nil && cancelled()) { wasCancelled = YES; break; }
		if ([NSDate timeIntervalSinceReferenceDate] > deadline) { timedOut = YES; break; }

		fd_set readSet; FD_ZERO(&readSet); FD_SET(pipeFds[0], &readSet);
		struct timeval tv; tv.tv_sec = 0; tv.tv_usec = 100000;
		int ready = select(pipeFds[0] + 1, &readSet, NULL, NULL, &tv);
		if (ready < 0) { if (errno == EINTR) continue; break; }
		if (ready == 0) continue;

		ssize_t n = read(pipeFds[0], buffer, sizeof(buffer));
		if (n > 0) {
			if (outputSink != NULL) outputSink(buffer, (size_t)n);
			if (digest != NULL) AGDigestFeed(digest, buffer, (size_t)n);
			if ([head length] < AGHeadKeep) {
				size_t room = AGHeadKeep - [head length];
				size_t take = ((size_t)n < room) ? (size_t)n : room;
				[head appendBytes:buffer length:take];
				if ((size_t)n > take) [tail appendBytes:buffer + take length:(size_t)n - take];
			} else {
				[tail appendBytes:buffer length:(size_t)n];
			}
			// Keep only the newest bytes: the END of build output is where errors are.
			if ([tail length] > AGTailWindow) {
				size_t cut = [tail length] - AGTailKeep;
				[tail replaceBytesInRange:NSMakeRange(0, cut) withBytes:NULL length:0];
				dropped += cut;
			}
		} else if (n == 0) {
			eof = YES;
		} else if (errno != EINTR && errno != EAGAIN) {
			break;
		}
	}
	close(pipeFds[0]);
	if (digest != NULL && digest->lineLength > 0) AGDigestEndLine(digest);   // last line without a newline

	if (timedOut || wasCancelled || setupHung) kill(-pid, SIGKILL);

	// Reap. The child may have closed stdout but still be running: bound the wait.
	int status = 0; BOOL reaped = NO;
	while (!reaped) {
		pid_t r = waitpid(pid, &status, WNOHANG);
		if (r == pid) { reaped = YES; break; }
		if (r < 0 && errno != EINTR) { reaped = YES; break; }
		if ([NSDate timeIntervalSinceReferenceDate] > deadline + 2.0 || timedOut || wasCancelled || setupHung) {
			kill(-pid, SIGKILL);
			// Never block here: a process stuck in the kernel survives SIGKILL, and an unbounded
			// waitpid() would freeze the whole tool call (the model would never get a result).
			BOOL gone = NO;
			for (int k = 0; k < 200; k++) {
				pid_t w = waitpid(pid, &status, WNOHANG);
				if (w == pid || (w < 0 && errno != EINTR)) { gone = YES; break; }
				usleep(10000);
			}
			if (!gone) {
				unkillable = YES;
				status = 0;
				pthread_attr_t reaperAttr; pthread_t reaper;
				pthread_attr_init(&reaperAttr);
				pthread_attr_setdetachstate(&reaperAttr, PTHREAD_CREATE_DETACHED);
				pthread_create(&reaper, &reaperAttr, AGReapThread, (void *)(intptr_t)pid);   // collects the zombie if it ever dies
				pthread_attr_destroy(&reaperAttr);
			}
			if (!timedOut && !wasCancelled && !setupHung) timedOut = YES;
			reaped = YES;
			break;
		}
		usleep(10000);
	}
	kill(-pid, SIGKILL); // sweep stragglers (background children) of the group

	int code = 0;
	NSString *signalNote = nil;
	if (WIFEXITED(status)) code = WEXITSTATUS(status);
	else if (WIFSIGNALED(status)) { code = 128 + WTERMSIG(status); signalNote = [NSString stringWithFormat:@"terminated by signal %d", WTERMSIG(status)]; }
	if (setupHung || unkillable) code = 124;
	*exitCodeOut = code;

	NSMutableData *all = [NSMutableData dataWithData:head];
	if (dropped > 0) {
		NSString *marker = [NSString stringWithFormat:@"\n[... %llu bytes of output omitted ...]\n", dropped];
		[all appendData:[marker dataUsingEncoding:NSUTF8StringEncoding]];
	}
	[all appendData:tail];

	NSString *text = [[[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding] autorelease];
	if (text == nil) text = [[[NSString alloc] initWithData:all encoding:NSISOLatin1StringEncoding] autorelease];
	if (text == nil) text = @"";

	NSMutableString *result = [NSMutableString stringWithString:text];
	if (timedOut) [result appendFormat:@"\n[timed out after %.0fs; process killed]", timeout];
	if (wasCancelled) [result appendString:@"\n[cancelled]"];
	if (setupHung) [result appendString:@"\n[GUARDRAIL] The command never started (process setup hung for 15s) and was killed."];
	if (unkillable) [result appendString:@"\n[the process could not be killed and was abandoned]"];
	if (signalNote != nil && !timedOut && !wasCancelled) [result appendFormat:@"\n[%@]", signalNote];
	if (sandboxProfile != nil && code == AGSandboxFailExit) [result appendString:@"\n[GUARDRAIL] The sandbox could not be applied; the command was not run."];
	return result;
}

#pragma mark - rm

/// `rm` is only offered inside the sandbox. This refuses the cases the sandbox cannot see:
/// removing the workspace itself, a folder that contains it, or the Theos directory.
+ (NSString *)rmProblemForArgv:(NSArray *)argv cwd:(NSString *)cwd workspace:(NSString *)workspace {
	NSString *theos = [AGPathJail canonicalPath:[AGGuardrails theosDirectory] relativeTo:@"/"];
	BOOL afterDashDash = NO;
	for (NSUInteger i = 1; i < [argv count]; i++) {
		NSString *arg = [argv objectAtIndex:i];
		if (!afterDashDash && [arg isEqualToString:@"--"]) { afterDashDash = YES; continue; }
		if (!afterDashDash && [arg hasPrefix:@"-"]) continue;
		NSString *canonical = [AGPathJail canonicalPath:arg relativeTo:cwd];
		if (canonical == nil) return @"[GUARDRAIL TRIGGERED] rm: cannot resolve that path.";
		if ([canonical isEqualToString:workspace] || [workspace hasPrefix:[canonical stringByAppendingString:@"/"]] ||
			(theos != nil && [canonical isEqualToString:theos])) {
			return @"[GUARDRAIL TRIGGERED] rm must not remove the workspace itself, a folder that contains it, or the Theos directory. Remove the files inside it instead.";
		}
	}
	return nil;
}

#pragma mark - Public entry point

+ (NSString *)runCommandLine:(NSString *)line workspace:(NSString *)workspace isCancelled:(BOOL (^)(void))cancelled {
	NSString *parseError = nil;
	NSArray *commands = [self parseCommandLine:line error:&parseError];
	if (commands == nil) return parseError;

	if (![self velocityAllowed]) return @"[GUARDRAIL] Velocity limit reached: too many shell commands in the last minute.";

	NSString *reason = nil;
	NSString *cwd = [AGGuardrails authorizePath:workspace relativeTo:@"/" forWrite:NO reason:&reason];
	if (cwd == nil) return [NSString stringWithFormat:@"[GUARDRAIL] Workspace is not usable: %@", reason];
	[[NSFileManager defaultManager] createDirectoryAtPath:cwd withIntermediateDirectories:YES attributes:nil error:nil];

	// Kernel sandbox (Seatbelt). If it cannot be applied the commands still run as before,
	// under the guardrails only, and `rm` is refused.
	NSString *sandboxProfile = nil, *sandboxReason = nil;
	BOOL sandboxed = [AGSandbox prepareForWorkspace:cwd profile:&sandboxProfile reason:&sandboxReason];
	NSString *workspaceRoot = [[cwd copy] autorelease];

	NSArray *env = [self environmentForWorkspace:workspace];
	id timeoutValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"agent_command_timeout"];
	NSTimeInterval timeout = (timeoutValue != nil) ? [timeoutValue doubleValue] : 120.0;
	if (timeout < 1.0) timeout = 120.0;
	if (timeout > 900.0) timeout = 900.0;
	NSNumber *timeoutOverride = [[[NSThread currentThread] threadDictionary] objectForKey:AGShellRunnerTimeoutKey];
	if ([timeoutOverride respondsToSelector:@selector(doubleValue)]) {   // set by AGJobs for background jobs
		timeout = [timeoutOverride doubleValue];
		if (timeout < 1.0) timeout = 1.0;
		if (timeout > 86400.0) timeout = 86400.0;
	}

	NSSet *allowed = [AGGuardrails allowedBinaries];
	NSMutableString *output = [NSMutableString string];
	BOOL multi = ([commands count] > 1);

	NSUInteger outputLimit = [AGAgentTools toolOutputLimit];
	// NSMutableData frees the digest on every return path below.
	AGDigest *digest = (AGDigest *)[[NSMutableData dataWithLength:sizeof(AGDigest)] mutableBytes];
	digest->budget = MIN((NSUInteger)AG_DIGEST_BYTES, outputLimit * 2 / 5);
	BOOL failed = NO;

	for (NSArray *tokens in commands) {
		if (cancelled != nil && cancelled()) { [output appendString:@"[cancelled]"]; break; }

		// 1. Glob expansion (never for the command name itself).
		NSMutableArray *argv = [NSMutableArray array];
		for (NSUInteger i = 0; i < [tokens count]; i++) {
			NSDictionary *token = [tokens objectAtIndex:i];
			NSString *value = [token objectForKey:@"s"];
			if (i > 0 && [[token objectForKey:@"glob"] boolValue]) {
				NSString *globError = nil;
				NSArray *expanded = [self expandGlob:value cwd:cwd error:&globError];
				if (expanded == nil) return globError;
				[argv addObjectsFromArray:expanded];
			} else {
				[argv addObject:value];
			}
		}
		NSString *bin = [argv objectAtIndex:0];

		// 2. Builtins.
		if ([bin isEqualToString:@"cd"]) {
			if ([argv count] > 2) return @"[GUARDRAIL] cd takes at most one argument.";
			if ([argv count] == 1) { cwd = [AGGuardrails authorizePath:workspace relativeTo:@"/" forWrite:NO reason:&reason]; continue; }
			NSString *target = [AGGuardrails authorizePath:[argv objectAtIndex:1] relativeTo:cwd forWrite:NO reason:&reason];
			if (target == nil) return [NSString stringWithFormat:@"[GUARDRAIL TRIGGERED] %@", reason];
			BOOL isDir = NO;
			if (![[NSFileManager defaultManager] fileExistsAtPath:target isDirectory:&isDir] || !isDir) {
				return [NSString stringWithFormat:@"cd: %@: No such directory", [argv objectAtIndex:1]];
			}
			cwd = target;
			continue;
		}
		if ([bin isEqualToString:@"pwd"]) { [output appendFormat:@"%@\n", cwd]; continue; }

		// 3. Policy.
		if (![allowed containsObject:bin]) {
			return [NSString stringWithFormat:@"[GUARDRAIL TRIGGERED] BLOCKED (Guardrails): Command '%@' is not in the allowed execution whitelist.", bin];
		}
		if ([bin isEqualToString:@"rm"]) {
			if (!sandboxed) {
				return [NSString stringWithFormat:@"[GUARDRAIL TRIGGERED] 'rm' is only available while the kernel sandbox is active (%@) Use the deleteFile tool instead.", (sandboxReason != nil) ? sandboxReason : @"it is not."];
			}
			if (![AGSandbox confinesWrites]) {
				return @"[GUARDRAIL TRIGGERED] 'rm' is only available while the kernel sandbox confines writes to the workspace (that switch is off in Settings > Agent Guardrails > Sandbox). Use the deleteFile tool instead.";
			}
			NSString *rmProblem = [self rmProblemForArgv:argv cwd:cwd workspace:workspaceRoot];
			if (rmProblem != nil) return rmProblem;
		}
		NSString *binaryPath = [AGGuardrails resolveBinary:bin];
		if (binaryPath == nil) {
			return [NSString stringWithFormat:@"[GUARDRAIL TRIGGERED] '%@' is allowed but was not found in: %@", bin, [[AGGuardrails execSearchPath] componentsJoinedByString:@":"]];
		}
		if (![AGGuardrails validateArgv:argv cwd:cwd reason:&reason]) {
			return [NSString stringWithFormat:@"[GUARDRAIL TRIGGERED] %@", reason];
		}

		// 3b. Programs that can run arbitrary code (make, python) need a human yes first.
		if ([AGApproval argvNeedsApproval:argv]) {
			NSString *denial = nil;
			BOOL approved = [AGApproval requestApprovalForKey:bin
				title:[NSString stringWithFormat:@"Agent wants to run %@", bin]
				detail:[AGApproval describeArgv:argv cwd:cwd]
				taskLabel:[NSString stringWithFormat:@"Allow %@ for this task", bin]
				isCancelled:cancelled denial:&denial];
			if (!approved) return denial;
		}

		// 4. Run.
		if (multi) {
			NSString *shown = [argv componentsJoinedByString:@" "];
			if ([shown length] > 100) shown = [[shown substringToIndex:100] stringByAppendingString:@"..."];
			[output appendFormat:@"$ %@\n", shown];
		}
		int exitCode = 0;
		NSString *text = [self executeBinary:binaryPath argv:argv cwd:cwd env:env sandboxProfile:sandboxProfile timeout:timeout isCancelled:cancelled exitCode:&exitCode digest:digest];
		[output appendString:text];
		if ([text length] > 0 && ![text hasSuffix:@"\n"]) [output appendString:@"\n"];
		if (exitCode != 0) {
			[output appendFormat:@"[exit code %d]\n", exitCode];
			failed = YES;
			break; // && semantics
		}
	}

	if (!sandboxed && sandboxReason != nil && [AGSandbox isExpected] && [output length] > 0) {
		[output appendFormat:@"\n[note: ran WITHOUT the kernel sandbox: %@]", sandboxReason];
	}
	// Only when the output is long enough to be clipped; short output already shows every error.
	// Appended last, so both the tail-biased clip and the jobs tool's tail keep it.
	if (failed && digest->used > 0 && [output length] > MIN(outputLimit, (NSUInteger)4000)) {
		NSString *errors = [NSString stringWithUTF8String:digest->text];
		if (errors == nil) errors = [NSString stringWithCString:digest->text encoding:NSISOLatin1StringEncoding];
		[output appendFormat:@"\n[errors found in the full output, first ones first]\n%@", errors];
		if (digest->more > 0) [output appendFormat:@"[%lu more error lines not shown: fix these and build again]\n", digest->more];
	}
	NSString *final = [output stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	return ([final length] > 0) ? final : @"(no output, exit code 0)";
}

@end
