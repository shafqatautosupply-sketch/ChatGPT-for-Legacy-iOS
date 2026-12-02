#import <Foundation/Foundation.h>

extern NSString * const AGHTTPErrorDomain;

/// Synchronous HTTPS client on top of the bundled libcurl 7.33 / OpenSSL 1.0.2
/// (iOS 6's NSURLConnection cannot negotiate TLS 1.2, which api endpoints need).
///
/// Compared with the original shim:
///  * certificate verification is ON, using the bundled cacert.pem
///    (Resources/cacert.pem). Turning it off is an explicit setting
///    (`ag_insecure_tls`), never a silent default;
///  * connect/transfer timeouts are enforced, and `isCancelled` aborts a
///    transfer in flight (so Stop works while waiting for the model);
///  * redirects are not followed (the API key header would be re-sent to the
///    redirect target);
///  * gzip is accepted, responses are capped, and errors carry curl's text.
/// Only options that exist in libcurl 7.33 are used (the bundled headers are 7.58).
@interface AGHTTPClient : NSObject

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)error
                       isCancelled:(BOOL (^)(void))cancelled;

/// Same, with cookies kept in `cookieFile` (Netscape format): cookies the server sets are saved
/// there and sent back on the next request that uses the same file. nil = no cookies at all (the
/// default for every other call). Used by webSearch so its requests carry a browser-like session.
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)error
                       isCancelled:(BOOL (^)(void))cancelled
                        cookieFile:(NSString *)cookieFile;

/// Streams the body of a GET straight to `path` (never buffered in memory) so big files fit
/// on a phone with little RAM. Redirects are NOT followed: a 3xx status and its Location header
/// are returned so the caller can vet the next address. The file is written whatever the
/// status is; the caller deletes it when `status` is not 2xx. Stops with an error once more
/// than `maxBytes` arrive. Gives up when the speed stays under 1 KB/s for 30 s, or after 30 min.
+ (BOOL)downloadURL:(NSURL *)url
             toPath:(NSString *)path
           maxBytes:(unsigned long long)maxBytes
        isCancelled:(BOOL (^)(void))cancelled
             status:(NSInteger *)status
           location:(NSString **)location
       bytesWritten:(unsigned long long *)written
              error:(NSError **)error;

+ (BOOL)isInsecureTLSEnabled;
+ (void)setInsecureTLSEnabled:(BOOL)enabled;

@end
