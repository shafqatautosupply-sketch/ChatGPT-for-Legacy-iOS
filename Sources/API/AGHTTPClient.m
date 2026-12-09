#import "AGHTTPClient.h"

#include "curl.h"
#include "easy.h"
#include <string.h>
#include <stdlib.h>
#include <strings.h>

NSString * const AGHTTPErrorDomain = @"AGHTTPErrorDomain";
static NSString * const AGInsecureTLSKey = @"ag_insecure_tls";
static const size_t AGMaxResponseBytes = 16 * 1024 * 1024;

typedef struct {
	char *memory;
	size_t size;
	BOOL overflow;
	char retryAfter[32];
	char location[512];
	BOOL (^cancelled)(void);
} AGTransfer;

static size_t AGWriteCallback(void *ptr, size_t size, size_t nmemb, void *userdata) {
	AGTransfer *t = (AGTransfer *)userdata;
	size_t real = size * nmemb;
	if (t->size + real > AGMaxResponseBytes) { t->overflow = YES; return 0; }
	char *grown = (char *)realloc(t->memory, t->size + real + 1);
	if (grown == NULL) return 0; // old block stays owned by `t` and is freed by the caller
	t->memory = grown;
	memcpy(t->memory + t->size, ptr, real);
	t->size += real;
	t->memory[t->size] = 0;
	return real;
}

static size_t AGHeaderCallback(char *buffer, size_t size, size_t nitems, void *userdata) {
	AGTransfer *t = (AGTransfer *)userdata;
	size_t real = size * nitems;
	static const char name[] = "retry-after:";
	if (real > sizeof(name) - 1 && strncasecmp(buffer, name, sizeof(name) - 1) == 0) {
		size_t i = sizeof(name) - 1, n = 0;
		while (i < real && (buffer[i] == ' ' || buffer[i] == '\t')) i++;
		while (i < real && n < sizeof(t->retryAfter) - 1 && buffer[i] != '\r' && buffer[i] != '\n') t->retryAfter[n++] = buffer[i++];
		t->retryAfter[n] = '\0';
	}
	static const char locName[] = "location:";
	if (real > sizeof(locName) - 1 && strncasecmp(buffer, locName, sizeof(locName) - 1) == 0) {
		size_t i = sizeof(locName) - 1, n = 0;
		while (i < real && (buffer[i] == ' ' || buffer[i] == '\t')) i++;
		while (i < real && n < sizeof(t->location) - 1 && buffer[i] != '\r' && buffer[i] != '\n') t->location[n++] = buffer[i++];
		t->location[n] = '\0';
	}
	return real;
}

// libcurl calls this at least once a second, more often while data moves.
static int AGProgressCallback(void *userdata, double dltotal, double dlnow, double ultotal, double ulnow) {
	AGTransfer *t = (AGTransfer *)userdata;
	return (t->cancelled != NULL && t->cancelled()) ? 1 : 0;
}

typedef struct {
	FILE *file;
	unsigned long long written, maxBytes;
	BOOL overflow, writeFailed;
	char location[2048];
	BOOL (^cancelled)(void);
} AGDownload;

static size_t AGDownloadWrite(void *ptr, size_t size, size_t nmemb, void *userdata) {
	AGDownload *d = (AGDownload *)userdata;
	size_t real = size * nmemb;
	if (d->written + real > d->maxBytes) { d->overflow = YES; return 0; }
	if (fwrite(ptr, 1, real, d->file) != real) { d->writeFailed = YES; return 0; }
	d->written += real;
	return real;
}

static size_t AGDownloadHeader(char *buffer, size_t size, size_t nitems, void *userdata) {
	AGDownload *d = (AGDownload *)userdata;
	size_t real = size * nitems;
	static const char name[] = "location:";
	if (real > sizeof(name) - 1 && strncasecmp(buffer, name, sizeof(name) - 1) == 0) {
		size_t i = sizeof(name) - 1, n = 0;
		while (i < real && (buffer[i] == ' ' || buffer[i] == '\t')) i++;
		while (i < real && n < sizeof(d->location) - 1 && buffer[i] != '\r' && buffer[i] != '\n') d->location[n++] = buffer[i++];
		d->location[n] = '\0';
	}
	return real;
}

static int AGDownloadProgress(void *userdata, double dltotal, double dlnow, double ultotal, double ulnow) {
	AGDownload *d = (AGDownload *)userdata;
	return (d->cancelled != NULL && d->cancelled()) ? 1 : 0;
}

@implementation AGHTTPClient

+ (BOOL)isInsecureTLSEnabled {
	return [[NSUserDefaults standardUserDefaults] boolForKey:AGInsecureTLSKey];
}
+ (void)setInsecureTLSEnabled:(BOOL)enabled {
	[[NSUserDefaults standardUserDefaults] setBool:enabled forKey:AGInsecureTLSKey];
}

+ (NSError *)errorForCurlCode:(int)code tls:(BOOL)verifying overflow:(BOOL)overflow {
	NSString *text = [NSString stringWithUTF8String:curl_easy_strerror((CURLcode)code)] ?: @"Network error";
	NSString *hint = @"";
	switch (code) {
		case 60: case 51: case 58: case 59: case 77: case 83:
			hint = verifying
				? @" The server certificate could not be verified. Check the device date and time first (a wrong clock breaks certificate checks). If it is correct, refresh Resources/cacert.pem, or as a last resort enable Settings > Agent > Insecure TLS."
				: @"";
			break;
		case 28: hint = @" The server did not answer in time."; break;
		case 6:  hint = @" Could not resolve the host name (no internet?)."; break;
		case 7:  hint = @" Could not connect to the server."; break;
		case 42: hint = @""; break;
		case 23: if (overflow) hint = @" Response exceeded the 16 MB safety limit."; break;
	}
	NSString *message = [NSString stringWithFormat:@"%@ (curl error %d).%@", text, code, hint];
	return [NSError errorWithDomain:AGHTTPErrorDomain code:code userInfo:[NSDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey]];
}

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)responsep
                             error:(NSError **)errorp
                       isCancelled:(BOOL (^)(void))cancelled {
	return [self sendSynchronousRequest:request returningResponse:responsep error:errorp isCancelled:cancelled cookieFile:nil];
}

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)responsep
                             error:(NSError **)errorp
                       isCancelled:(BOOL (^)(void))cancelled
                        cookieFile:(NSString *)cookieFile {
	BOOL isHTTPS = [[[[request URL] scheme] lowercaseString] isEqualToString:@"https"];
	BOOL insecure = [self isInsecureTLSEnabled];
	NSString *caPath = nil;
	if (isHTTPS && !insecure) {
		caPath = [[NSUserDefaults standardUserDefaults] stringForKey:@"ag_ca_bundle_path"]; // optional override, no rebuild needed
		if ([caPath length] == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:caPath]) {
			caPath = [[NSBundle mainBundle] pathForResource:@"cacert" ofType:@"pem"];
		}
		if (caPath == nil) {
			if (errorp) *errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:-1 userInfo:[NSDictionary dictionaryWithObject:
				@"cacert.pem is missing from the app bundle, so HTTPS certificates cannot be verified. Rebuild with Resources/cacert.pem, or enable Settings > Agent > Insecure TLS." forKey:NSLocalizedDescriptionKey]];
			return nil;
		}
	}

	AGTransfer transfer;
	memset(&transfer, 0, sizeof(transfer));
	transfer.cancelled = cancelled;

	CURL *curl = curl_easy_init();
	if (curl == NULL) {
		if (errorp) *errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:1 userInfo:[NSDictionary dictionaryWithObject:@"Could not initialise the network library." forKey:NSLocalizedDescriptionKey]];
		return nil;
	}

	curl_easy_setopt(curl, CURLOPT_URL, [[[request URL] absoluteString] UTF8String]);
	curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
	curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
	curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 20L);
	NSTimeInterval timeout = [request timeoutInterval];
	curl_easy_setopt(curl, CURLOPT_TIMEOUT, (long)((timeout > 1.0) ? timeout : 120.0));
	curl_easy_setopt(curl, CURLOPT_ENCODING, ""); // all encodings libcurl was built with (gzip via the bundled libz)
	if ([cookieFile length] > 0) {   // read the saved cookies, and write them back when the handle is closed
		curl_easy_setopt(curl, CURLOPT_COOKIEFILE, [cookieFile fileSystemRepresentation]);
		curl_easy_setopt(curl, CURLOPT_COOKIEJAR, [cookieFile fileSystemRepresentation]);
	}

	if (!isHTTPS) {
		// plain http: nothing to verify (the settings screen warns about sending a key this way)
	} else if (insecure) {
		curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 0L);
		curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 0L);
	} else {
		curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
		curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);
		curl_easy_setopt(curl, CURLOPT_CAINFO, [caPath fileSystemRepresentation]);
	}

	NSString *method = [request HTTPMethod];
	NSData *body = [request HTTPBody];
	if ([method isEqualToString:@"POST"]) {
		curl_easy_setopt(curl, CURLOPT_POSTFIELDS, [body bytes]);
		curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, (long)[body length]);
	} else if ([method isEqualToString:@"DELETE"]) {
		curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");
	} else {
		curl_easy_setopt(curl, CURLOPT_HTTPGET, 1L);
	}

	struct curl_slist *headerList = NULL;
	NSDictionary *headers = [request allHTTPHeaderFields];
	for (NSString *key in headers) {
		headerList = curl_slist_append(headerList, [[NSString stringWithFormat:@"%@: %@", key, [headers objectForKey:key]] UTF8String]);
	}
	headerList = curl_slist_append(headerList, "Expect:"); // no 100-continue round trip for big bodies
	curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headerList);

	curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, AGWriteCallback);
	curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void *)&transfer);
	curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, AGHeaderCallback);
	curl_easy_setopt(curl, CURLOPT_HEADERDATA, (void *)&transfer);
	curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
	curl_easy_setopt(curl, CURLOPT_PROGRESSFUNCTION, AGProgressCallback);
	curl_easy_setopt(curl, CURLOPT_PROGRESSDATA, (void *)&transfer);

	int result = (int)curl_easy_perform(curl);
	long statusCode = 0;
	curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &statusCode);
	curl_slist_free_all(headerList);
	curl_easy_cleanup(curl);

	NSData *data = nil;
	if (result == 0) {
		data = [NSData dataWithBytes:(transfer.memory ? transfer.memory : "") length:transfer.size];
		if (responsep != NULL) {
			NSMutableDictionary *fields = [NSMutableDictionary dictionary];
			if (transfer.retryAfter[0] != '\0') [fields setObject:[NSString stringWithUTF8String:transfer.retryAfter] forKey:@"Retry-After"];
			if (transfer.location[0] != '\0') [fields setObject:[NSString stringWithUTF8String:transfer.location] forKey:@"Location"];
			*responsep = [[[NSHTTPURLResponse alloc] initWithURL:[request URL] statusCode:(NSInteger)statusCode HTTPVersion:@"HTTP/1.1" headerFields:fields] autorelease];
		}
	} else if (errorp != NULL) {
		*errorp = [self errorForCurlCode:result tls:(isHTTPS && !insecure) overflow:transfer.overflow];
	}
	if (transfer.memory != NULL) free(transfer.memory);
	return data;
}

+ (BOOL)downloadURL:(NSURL *)url toPath:(NSString *)path maxBytes:(unsigned long long)maxBytes
        isCancelled:(BOOL (^)(void))cancelled status:(NSInteger *)statusp location:(NSString **)locationp
       bytesWritten:(unsigned long long *)writtenp error:(NSError **)errorp {
	NSString *scheme = [[url scheme] lowercaseString];
	BOOL isHTTPS = [scheme isEqualToString:@"https"];
	if (!isHTTPS && ![scheme isEqualToString:@"http"]) {
		if (errorp) *errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:-2 userInfo:[NSDictionary dictionaryWithObject:@"Only http and https addresses are allowed." forKey:NSLocalizedDescriptionKey]];
		return NO;
	}
	BOOL insecure = [self isInsecureTLSEnabled];
	NSString *caPath = nil;
	if (isHTTPS && !insecure) {
		caPath = [[NSUserDefaults standardUserDefaults] stringForKey:@"ag_ca_bundle_path"];
		if ([caPath length] == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:caPath]) caPath = [[NSBundle mainBundle] pathForResource:@"cacert" ofType:@"pem"];
		if (caPath == nil) {
			if (errorp) *errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:-1 userInfo:[NSDictionary dictionaryWithObject:
				@"cacert.pem is missing from the app bundle, so HTTPS certificates cannot be verified." forKey:NSLocalizedDescriptionKey]];
			return NO;
		}
	}

	AGDownload download;
	memset(&download, 0, sizeof(download));
	download.maxBytes = maxBytes;
	download.cancelled = cancelled;
	download.file = fopen([path fileSystemRepresentation], "wb");
	if (download.file == NULL) {
		if (errorp) *errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:-3 userInfo:[NSDictionary dictionaryWithObject:@"Could not create the destination file." forKey:NSLocalizedDescriptionKey]];
		return NO;
	}

	CURL *curl = curl_easy_init();
	if (curl == NULL) {
		fclose(download.file);
		if (errorp) *errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:1 userInfo:[NSDictionary dictionaryWithObject:@"Could not initialise the network library." forKey:NSLocalizedDescriptionKey]];
		return NO;
	}
	curl_easy_setopt(curl, CURLOPT_URL, [[url absoluteString] UTF8String]);
	curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
	curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
	curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 20L);
	curl_easy_setopt(curl, CURLOPT_TIMEOUT, 1800L);
	curl_easy_setopt(curl, CURLOPT_LOW_SPEED_LIMIT, 1024L);
	curl_easy_setopt(curl, CURLOPT_LOW_SPEED_TIME, 30L);
	curl_easy_setopt(curl, CURLOPT_ENCODING, "");
	curl_easy_setopt(curl, CURLOPT_USERAGENT, "Agentic/1.0 (iOS 6)");
	curl_easy_setopt(curl, CURLOPT_HTTPGET, 1L);
	if (isHTTPS) {
		if (insecure) {
			curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 0L);
			curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 0L);
		} else {
			curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
			curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);
			curl_easy_setopt(curl, CURLOPT_CAINFO, [caPath fileSystemRepresentation]);
		}
	}
	curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, AGDownloadWrite);
	curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void *)&download);
	curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, AGDownloadHeader);
	curl_easy_setopt(curl, CURLOPT_HEADERDATA, (void *)&download);
	curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
	curl_easy_setopt(curl, CURLOPT_PROGRESSFUNCTION, AGDownloadProgress);
	curl_easy_setopt(curl, CURLOPT_PROGRESSDATA, (void *)&download);

	int result = (int)curl_easy_perform(curl);
	long statusCode = 0;
	curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &statusCode);
	curl_easy_cleanup(curl);
	fclose(download.file);

	if (statusp) *statusp = (NSInteger)statusCode;
	if (writtenp) *writtenp = download.written;
	if (locationp) *locationp = (download.location[0] != '\0') ? [NSString stringWithUTF8String:download.location] : nil;
	if (result != 0) {
		if (errorp) {
			if (download.overflow) {
				*errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:23 userInfo:[NSDictionary dictionaryWithObject:
					[NSString stringWithFormat:@"The file is larger than the %llu MB limit; the download was stopped.", maxBytes / (1024ULL * 1024ULL)] forKey:NSLocalizedDescriptionKey]];
			} else if (download.writeFailed) {
				*errorp = [NSError errorWithDomain:AGHTTPErrorDomain code:23 userInfo:[NSDictionary dictionaryWithObject:@"Writing the file failed (disk full?)." forKey:NSLocalizedDescriptionKey]];
			} else {
				*errorp = [self errorForCurlCode:result tls:(isHTTPS && !insecure) overflow:NO];
			}
		}
		return NO;
	}
	return YES;
}

@end
