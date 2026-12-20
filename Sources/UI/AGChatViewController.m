#import "AGChatViewController.h"
#import "AGChatClient.h"
#import "AGProviderConfig.h"
#import "AGConversation.h"
#import "AGMessage.h"
#import "AGMessageRenderer.h"
#import "AGConversationsViewController.h"
#import "AGConversationStore.h"
#import "AGSettingsViewController.h"
#import "AGWebBridge.h"
#import "AGWebAPI.h"
#import <QuartzCore/QuartzCore.h>

// UITextView on iOS 6 insets its text by 8pt on each side.
static const CGFloat AGTextViewHorizontalPadding = 16.0f;
static const CGFloat AGTextViewTopPadding = 8.0f;

// Multi-line input box. One line is exactly the old 30pt text field in a 44pt toolbar.
static const CGFloat AGInputFieldWidth = 248.0f;
static const CGFloat AGInputFieldChrome = 12.0f;       // 30pt single line = 12 + one 18pt line
static const CGFloat AGInputToolbarMargin = 14.0f;     // 44pt toolbar - 30pt field
static const NSUInteger AGInputMaxLines = 5;           // beyond this the box scrolls

@interface AGChatViewController () <UITextViewDelegate, AGConversationsViewControllerDelegate, UIGestureRecognizerDelegate, AGWebBridge>

@property (nonatomic, retain) UITextView *chatTextView;
@property (nonatomic, retain) UIToolbar *toolbar;
@property (nonatomic, retain) UITextView *inputField;       // the text you type (transparent, multi-line)
@property (nonatomic, retain) UITextField *inputBackdrop;   // an empty rounded-rect text field: draws the native border/shadow
@property (nonatomic, retain) UIView *inputContainer;
@property (nonatomic, assign) CGFloat inputToolbarHeight;
@property (nonatomic, retain) UIBarButtonItem *sendButton;
@property (nonatomic, retain) NSString *currentConversationIdentifier;
@property (nonatomic, retain) NSMutableAttributedString *fullChatAttributedString;
/// One entry per displayed message, in step with `messages`: character length and
/// laid-out height of its segment. They let us append, trim the oldest message and
/// find "where does the newest message start" without re-measuring the whole log.
@property (nonatomic, retain) NSMutableArray *segmentLengths;
@property (nonatomic, retain) NSMutableArray *segmentHeights;
@property (nonatomic, assign) double totalHeight;
@property (nonatomic, assign) NSUInteger scrollRequestID;
@property (nonatomic, assign) NSUInteger rebuildGeneration;
@property (nonatomic, assign) CGFloat keyboardOverlapHeight;
@property (nonatomic, assign) BOOL requestInFlight;
@property (nonatomic, assign) BOOL isFullScreenMode;
@property (nonatomic, assign) BOOL lastTerminalState;
@property (nonatomic, assign) BOOL lastMarkdownState;
@property (nonatomic, assign) NSInteger lastLimit;
@property (nonatomic, retain) UITapGestureRecognizer *tapGesture;

@end

@implementation AGChatViewController

@synthesize chatTextView = _chatTextView;
@synthesize toolbar = _toolbar;
@synthesize inputField = _inputField;
@synthesize inputBackdrop = _inputBackdrop;
@synthesize inputContainer = _inputContainer;
@synthesize inputToolbarHeight = _inputToolbarHeight;
@synthesize sendButton = _sendButton;
@synthesize messages = _messages;
@synthesize allMessages = _allMessages;
@synthesize currentConversationIdentifier = _currentConversationIdentifier;
@synthesize fullChatAttributedString = _fullChatAttributedString;
@synthesize segmentLengths = _segmentLengths;
@synthesize segmentHeights = _segmentHeights;
@synthesize totalHeight = _totalHeight;
@synthesize scrollRequestID = _scrollRequestID;
@synthesize rebuildGeneration = _rebuildGeneration;
@synthesize keyboardOverlapHeight = _keyboardOverlapHeight;
@synthesize requestInFlight = _requestInFlight;
@synthesize isFullScreenMode = _isFullScreenMode;
@synthesize lastTerminalState = _lastTerminalState;
@synthesize lastMarkdownState = _lastMarkdownState;
@synthesize lastLimit = _lastLimit;
@synthesize tapGesture = _tapGesture;

- (id)init {
	self = [super init];
	if (self) {
		_messages = [[NSMutableArray alloc] init];
		_allMessages = [[NSMutableArray alloc] init];
		_fullChatAttributedString = [[NSMutableAttributedString alloc] init];
		_segmentLengths = [[NSMutableArray alloc] init];
		_segmentHeights = [[NSMutableArray alloc] init];
		_lastLimit = -1;
		self.title = [AGChatClient isAgentModeEnabled] ? @"Agent" : @"Chat";
	}
	return self;
}

- (void)loadView {
	[super loadView];
	
	self.view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
	[self updateThemeStyling];

	UITextView *chatTextView = [[[UITextView alloc] initWithFrame:CGRectZero] autorelease];
	chatTextView.editable = NO;
	chatTextView.alwaysBounceVertical = YES;
	chatTextView.alwaysBounceHorizontal = NO;
	chatTextView.showsHorizontalScrollIndicator = NO;
	chatTextView.directionalLockEnabled = YES;
	chatTextView.delegate = self;
	self.chatTextView = chatTextView;
	[self.view addSubview:self.chatTextView];

	UIToolbar *toolbar = [[[UIToolbar alloc] initWithFrame:CGRectMake(0, self.view.frame.size.height - 44, self.view.frame.size.width, 44)] autorelease];
	toolbar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
	toolbar.barStyle = UIBarStyleDefault;
    toolbar.translucent = NO;
	self.toolbar = toolbar;
	[self.view addSubview:self.toolbar];

	// The visuals stay the system's own: an empty UITextField with the rounded-rect border draws the
	// frame, inner shadow and white fill exactly as before. A transparent UITextView sits on top of it
	// and does the typing, so line breaks survive pasting.
	self.inputToolbarHeight = 44.0f;
	UIView *inputContainer = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, AGInputFieldWidth, 30)] autorelease];
	UITextField *backdrop = [[[UITextField alloc] initWithFrame:inputContainer.bounds] autorelease];
	backdrop.borderStyle = UITextBorderStyleRoundedRect;
	backdrop.userInteractionEnabled = NO;
	backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[inputContainer addSubview:backdrop];

	UITextView *inputField = [[[UITextView alloc] initWithFrame:inputContainer.bounds] autorelease];
	inputField.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	inputField.backgroundColor = [UIColor clearColor];
	inputField.opaque = NO;
	inputField.font = [UIFont systemFontOfSize:15.0f];
	// UITextView pads 8pt top and bottom; the 30pt field wants 6pt, so pull the text up by 2pt.
	inputField.contentInset = UIEdgeInsetsMake(-2.0f, 0.0f, -2.0f, 0.0f);
	inputField.bounces = NO;
	inputField.alwaysBounceVertical = NO;
	inputField.showsHorizontalScrollIndicator = NO;
	inputField.scrollsToTop = NO;   // the status-bar tap belongs to the chat log
	inputField.delegate = self;
	[inputContainer addSubview:inputField];
	self.inputContainer = inputContainer;
	self.inputBackdrop = backdrop;
	self.inputField = inputField;
    
    UIBarButtonItem *leftSpace = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil] autorelease];
    leftSpace.width = -4.0;
    
	UIBarButtonItem *inputItem = [[[UIBarButtonItem alloc] initWithCustomView:inputContainer] autorelease];
    
    UIBarButtonItem *spacer = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil] autorelease];
    
	self.sendButton = [[[UIBarButtonItem alloc] initWithTitle:@"Send" 
                                                       style:UIBarButtonItemStyleBordered 
                                                      target:self 
                                                      action:@selector(sendOrStopTapped)] autorelease];
    
	self.toolbar.items = [NSArray arrayWithObjects:leftSpace, inputItem, spacer, self.sendButton, nil];
    
    UILongPressGestureRecognizer *longPress = [[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleFullscreenGesture:)] autorelease];
    longPress.minimumPressDuration = 0.5;
    [self.toolbar addGestureRecognizer:longPress];

    [self updateThemeStyling];
}

- (void)updateThemeStyling {
    BOOL isTerminal = [AGChatClient isTerminalModeEnabled];
    BOOL isAgent = [AGChatClient isAgentModeEnabled];
    self.title = isAgent ? @"Agent" : @"Chat";

    if (isTerminal) {
        self.view.backgroundColor = [UIColor blackColor];
        if (self.chatTextView) {
            self.chatTextView.backgroundColor = [UIColor blackColor];
            self.chatTextView.textColor = [UIColor colorWithRed:0.15f green:0.95f blue:0.15f alpha:1.0f];
            UIFont *terminalFont = [UIFont fontWithName:@"Menlo" size:13.0f];
            if (!terminalFont) terminalFont = [UIFont fontWithName:@"Courier" size:13.0f];
            if (!terminalFont) terminalFont = [UIFont boldSystemFontOfSize:13.0f];
            self.chatTextView.font = terminalFont;
        }
        if (self.toolbar) {
            self.toolbar.barStyle = UIBarStyleDefault;
        }
        if (self.inputField) {
            self.inputBackdrop.backgroundColor = [UIColor whiteColor];
            self.inputField.textColor = [UIColor blackColor];
        }
    } else {
        self.view.backgroundColor = [UIColor colorWithRed:220/255.0 green:230/255.0 blue:240/255.0 alpha:1.0];
        if (self.chatTextView) {
            self.chatTextView.backgroundColor = [UIColor colorWithRed:220/255.0 green:230/255.0 blue:240/255.0 alpha:1.0];
            self.chatTextView.textColor = [UIColor blackColor];
            self.chatTextView.font = [UIFont systemFontOfSize:14.0f];
        }
        if (self.toolbar) {
            self.toolbar.barStyle = UIBarStyleDefault;
        }
        if (self.inputField) {
            self.inputBackdrop.backgroundColor = [UIColor whiteColor];
            self.inputField.textColor = [UIColor blackColor];
        }
    }
}

- (void)handleFullscreenGesture:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        self.isFullScreenMode = !self.isFullScreenMode;
        [[UIApplication sharedApplication] setStatusBarHidden:self.isFullScreenMode withAnimation:UIStatusBarAnimationSlide];
        [self.navigationController setNavigationBarHidden:self.isFullScreenMode animated:YES];
    }
}

#pragma mark - Rendering

- (CGFloat)textWidth {
    CGFloat width = self.chatTextView.bounds.size.width;
    if (width <= 0) width = [UIScreen mainScreen].bounds.size.width;
    return width - AGTextViewHorizontalPadding;
}

/// Content-space Y of the first line of the newest message.
/// The heights we add up per message are estimates (boundingRect) and the text view lays the same text out
/// a little differently, so the error grew with every message. For normal sizes the text view is asked for
/// the real position of the header line. Walking a huge document that way is slow (it spun the CPU on very
/// long outputs), so then the estimate is scaled by how far the text view's real content height is from
/// our total: no walking, and the error stays proportional instead of piling up.
- (CGFloat)startYOfLastMessage {
    UITextView *tv = self.chatTextView;
    NSUInteger count = [self.segmentLengths count];
    if (count == 0) return 0.0f;
    double lastHeight = [[self.segmentHeights lastObject] doubleValue];
    NSUInteger length = [self.fullChatAttributedString length];
    NSUInteger lastLength = [[self.segmentLengths lastObject] unsignedIntegerValue];

    if (lastLength > 0 && lastLength <= 3000 && length <= 60000) {
        NSInteger index = (NSInteger)(length - lastLength);
        UITextPosition *from = [tv positionFromPosition:tv.beginningOfDocument offset:index];
        UITextPosition *to = (from != nil) ? [tv positionFromPosition:from offset:1] : nil;
        UITextRange *range = (from != nil && to != nil) ? [tv textRangeFromPosition:from toPosition:to] : nil;
        if (range != nil) {
            CGRect rect = [tv firstRectForRange:range];
            if (!CGRectIsNull(rect) && !CGRectIsInfinite(rect) && rect.size.height > 0.0f && rect.origin.y == rect.origin.y) return rect.origin.y;
        }
    }
    double ratio = 1.0;
    double real = tv.contentSize.height - 2.0 * AGTextViewTopPadding;
    if (self.totalHeight > 0.0 && real > 0.0) ratio = MIN(MAX(real / self.totalHeight, 0.8), 1.4);
    return (CGFloat)((self.totalHeight - lastHeight) * ratio) + AGTextViewTopPadding;
}

- (void)applyScrollToLastMessageAnimated:(BOOL)animated {
    UITextView *tv = self.chatTextView;
    [tv layoutIfNeeded];
    CGFloat maxOffset = MAX(0.0f, tv.contentSize.height - tv.bounds.size.height + tv.contentInset.bottom);
    CGFloat target = MIN(MAX(0.0f, [self startYOfLastMessage] - 4.0f), maxOffset);
    if (fabs(tv.contentOffset.y - target) < 1.0f) return;
    CGPoint offset = CGPointMake(0.0f, target);
    if (animated) [UIView animateWithDuration:0.25f animations:^{ tv.contentOffset = offset; }];
    else tv.contentOffset = offset;
}

/// Scrolls so the START of the newest message (its ASSISTANT / TOOL RESULT header) is at the top.
/// iOS 6 updates a UITextView's contentSize and line layout a moment AFTER attributedText is set, so the
/// position is checked again shortly afterwards and corrected. A newer request cancels the older checks,
/// and so does the user touching the chat.
- (void)scrollToStartOfLastMessageAnimated:(BOOL)animated {
    NSUInteger request = ++self.scrollRequestID;
    [self applyScrollToLastMessageAnimated:animated];
    static const double delays[2] = { 0.15, 0.6 };
    for (int i = 0; i < 2; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (request != self.scrollRequestID) return;
            if (self.chatTextView.isDragging || self.chatTextView.isDecelerating) { self.scrollRequestID++; return; }
            [self applyScrollToLastMessageAnimated:NO];
        });
    }
}

/// Adds a message to the transcript and to the screen. O(size of this message):
/// the old code copied the whole log and re-measured all of it for every message.
- (void)addMessage:(AGMessage *)message {
    [self.allMessages addObject:message];
    [self.messages addObject:message];
    [self appendSegmentForMessage:message];
}

- (void)appendSegmentForMessage:(AGMessage *)message {
    BOOL terminal = [AGChatClient isTerminalModeEnabled];
    BOOL markdown = [AGChatClient isMarkdownEnabled];
    NSAttributedString *segment = [AGMessageRenderer segmentForMessage:message terminal:terminal markdown:markdown];
    double height = [AGMessageRenderer heightForMessage:message segment:segment width:[self textWidth]];

    [self.fullChatAttributedString appendAttributedString:segment];
    [self.segmentLengths addObject:[NSNumber numberWithUnsignedInteger:[segment length]]];
    [self.segmentHeights addObject:[NSNumber numberWithDouble:height]];
    self.totalHeight += height;

    // Keep only the newest `limit` messages on screen: drop the oldest segment in place.
    NSInteger limit = [AGConversationStore loadedMessageLimit];
    while (limit > 0 && (NSInteger)[self.messages count] > limit) {
        [self.messages removeObjectAtIndex:0];
        NSUInteger dropLength = [[self.segmentLengths objectAtIndex:0] unsignedIntegerValue];
        double dropHeight = [[self.segmentHeights objectAtIndex:0] doubleValue];
        [self.fullChatAttributedString deleteCharactersInRange:NSMakeRange(0, dropLength)];
        [self.segmentLengths removeObjectAtIndex:0];
        [self.segmentHeights removeObjectAtIndex:0];
        self.totalHeight -= dropHeight;
    }

    self.chatTextView.attributedText = self.fullChatAttributedString;
    [self scrollToStartOfLastMessageAnimated:YES];
}

/// Rebuilds the screen from `allMessages` (chat loaded, theme/markdown/limit changed).
/// Segment rendering is warmed on a background thread; assembly happens on the main
/// thread from the CURRENT window, and only the newest rebuild is applied, so
/// quick successive changes can no longer show stale content.
- (void)rebuildLog {
    NSInteger limit = [AGConversationStore loadedMessageLimit];
    NSUInteger total = [self.allMessages count];
    NSArray *window = (limit > 0 && (NSInteger)total > limit)
        ? [self.allMessages subarrayWithRange:NSMakeRange(total - (NSUInteger)limit, (NSUInteger)limit)]
        : [NSArray arrayWithArray:self.allMessages];
    self.messages = [NSMutableArray arrayWithArray:window];

    BOOL terminal = [AGChatClient isTerminalModeEnabled];
    BOOL markdown = [AGChatClient isMarkdownEnabled];
    NSUInteger generation = ++self.rebuildGeneration;
    NSArray *snapshot = window;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        for (AGMessage *message in snapshot) [AGMessageRenderer segmentForMessage:message terminal:terminal markdown:markdown];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.rebuildGeneration) return; // a newer rebuild superseded this one

            NSMutableAttributedString *log = [[[NSMutableAttributedString alloc] init] autorelease];
            [self.segmentLengths removeAllObjects];
            [self.segmentHeights removeAllObjects];
            double total = 0;
            CGFloat width = [self textWidth];
            for (AGMessage *message in self.messages) {
                NSAttributedString *segment = [AGMessageRenderer segmentForMessage:message terminal:terminal markdown:markdown];
                double height = [AGMessageRenderer heightForMessage:message segment:segment width:width];
                [log appendAttributedString:segment];
                [self.segmentLengths addObject:[NSNumber numberWithUnsignedInteger:[segment length]]];
                [self.segmentHeights addObject:[NSNumber numberWithDouble:height]];
                total += height;
            }
            self.fullChatAttributedString = log;
            self.totalHeight = total;
            self.chatTextView.text = nil;
            self.chatTextView.attributedText = log;

            if ([self.messages count] > 0) [self scrollToStartOfLastMessageAnimated:NO];
        });
    });
}

- (void)sendOrStopTapped {
    NSString *trimmedText = [self.inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (self.requestInFlight) {
        [AGChatClient cancelCurrentAgentTask];
        self.requestInFlight = NO;
        [self updateSendButtonTitle];
        return;
    }

    if ([trimmedText length] == 0) return;

    self.inputField.text = @"";
    [self updateInputHeightAnimated:NO];
    [self dismissKeyboard];
    [self submitUserText:trimmedText];
}

/// Adds a user message and starts a run. Used by the Send button and by the web page.
- (void)submitUserText:(NSString *)text {
    AGMessage *outgoing = [AGMessage messageWithRole:@"user" content:text];
    [self addMessage:outgoing];
    [self persistCurrentConversation];

    self.requestInFlight = YES;
    [self updateSendButtonTitle];
    [AGChatClient createChatCompletionWithMessages:self.allMessages conversationID:self.currentConversationIdentifier];
}

- (void)updateSendButtonTitle {
    self.sendButton.title = self.requestInFlight ? @"Stop" : @"Send";
}

- (void)viewDidLoad {
	[super viewDidLoad];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(apiResponseReceived:) name:AGAPIResponseNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(apiStatusDidChange:) name:AGAPIStatusDidChangeNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(terminalModeChanged:) name:AGTerminalModeChangedNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(agentModeChanged:) name:AGAgentModeChangedNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(markdownModeChanged:) name:AGMarkdownModeChangedNotification object:nil];

	self.navigationItem.leftBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:@"Chats" style:UIBarButtonItemStyleBordered target:self action:@selector(showConversations)] autorelease];
	self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:@"Settings" style:UIBarButtonItemStyleBordered target:self action:@selector(showSettings)] autorelease];

	self.tapGesture = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleViewTap:)] autorelease];
	self.tapGesture.cancelsTouchesInView = NO;
    self.tapGesture.delegate = self;
	[self.view addGestureRecognizer:self.tapGesture];

	[self resetToNewConversation];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.tapGesture) {
        CGPoint location = [touch locationInView:self.view];
        if (CGRectContainsPoint(self.toolbar.frame, location)) return NO;
    }
    return YES;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateThemeStyling];

    BOOL terminal = [AGChatClient isTerminalModeEnabled];
    BOOL markdown = [AGChatClient isMarkdownEnabled];
    NSInteger limit = [AGConversationStore loadedMessageLimit];
    if (self.lastLimit == -1) { self.lastLimit = limit; self.lastTerminalState = terminal; self.lastMarkdownState = markdown; }

    // Rebuild only if a setting that changes the rendering actually changed.
    if (terminal != self.lastTerminalState || markdown != self.lastMarkdownState || limit != self.lastLimit) {
        self.lastTerminalState = terminal;
        self.lastMarkdownState = markdown;
        self.lastLimit = limit;
        if ([self.allMessages count] > 0) [self rebuildLog];
    }
}

- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self layoutForCurrentBounds]; }

/// The chat only scrolls up and down. If the text view ever lays out wider than the screen, drag sideways
/// does nothing instead of dragging the page.
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == self.chatTextView && scrollView.contentOffset.x != 0.0f) {
        scrollView.contentOffset = CGPointMake(0.0f, scrollView.contentOffset.y);
    }
}

- (void)layoutForCurrentBounds {
    CGRect bounds = self.view.bounds;
    CGFloat toolbarHeight = [self currentToolbarHeight];
    CGFloat bottomInset = self.keyboardOverlapHeight;
    
    self.toolbar.frame = CGRectMake(0.0f, bounds.size.height - bottomInset - toolbarHeight, bounds.size.width, toolbarHeight);
    self.chatTextView.frame = CGRectMake(0.0f, 0.0f, bounds.size.width, bounds.size.height - toolbarHeight - bottomInset);
    
    UIEdgeInsets contentInsets = UIEdgeInsetsMake(0.0f, 0.0f, toolbarHeight, 0.0f);
    self.chatTextView.contentInset = contentInsets;
    self.chatTextView.scrollIndicatorInsets = UIEdgeInsetsZero;
    CGSize content = self.chatTextView.contentSize;
    if (content.width > bounds.size.width + 0.5f) self.chatTextView.contentSize = CGSizeMake(bounds.size.width, content.height);
}

- (void)scrollToBottomAnimated:(BOOL)animated {
    CGFloat contentHeight = self.chatTextView.contentSize.height;
    CGFloat visibleHeight = self.chatTextView.bounds.size.height;
    if (contentHeight > visibleHeight) {
        CGPoint bottomOffset = CGPointMake(0.0f, contentHeight - visibleHeight + [self currentToolbarHeight]);
        if (animated) [UIView animateWithDuration:0.25f animations:^{ self.chatTextView.contentOffset = bottomOffset; }];
        else self.chatTextView.contentOffset = bottomOffset;
    }
}

- (void)resetToNewConversation {
    [self stopRunningRequest];
    [self.messages removeAllObjects];
    [self.allMessages removeAllObjects];
    [self.segmentLengths removeAllObjects];
    [self.segmentHeights removeAllObjects];
    self.totalHeight = 0;
    self.rebuildGeneration++;
    [self.fullChatAttributedString replaceCharactersInRange:NSMakeRange(0, [self.fullChatAttributedString length]) withString:@""];
    self.chatTextView.text = @"";
    self.chatTextView.attributedText = nil;
    self.currentConversationIdentifier = [AGConversationStore nextConversationIdentifier];
    [AGConversationStore setCurrentConversationIdentifier:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:AGWebConversationChangedNotification object:nil];
}

/// Switching or clearing a chat must stop the agent: its replies would otherwise
/// be appended to whichever chat is on screen when they arrive.
- (void)stopRunningRequest {
    [AGChatClient cancelCurrentAgentTask];
    self.requestInFlight = NO;
    [self updateSendButtonTitle];
}

- (void)persistCurrentConversation {
    // The snapshot is taken here (main thread); the store writes it on its own serial queue.
    [AGConversationStore saveMessagesAsync:self.allMessages conversationID:self.currentConversationIdentifier title:nil];
}

#pragma mark - Multi-line input

- (CGFloat)currentToolbarHeight { return (self.inputToolbarHeight >= 44.0f) ? self.inputToolbarHeight : 44.0f; }

- (void)textViewDidChange:(UITextView *)textView {
    if (textView == self.inputField) [self updateInputHeightAnimated:YES];
}

/// Grows the box with its text (1 to AGInputMaxLines lines), then lays the toolbar and chat out again.
- (void)updateInputHeightAnimated:(BOOL)animated {
    UITextView *field = self.inputField;
    if (field == nil) return;
    CGFloat lineHeight = ceilf(field.font.lineHeight);
    NSString *text = (field.text != nil) ? field.text : @"";
    // sizeWithFont ignores a trailing line break, but the caret is already on the next line.
    if ([text length] == 0 || [text hasSuffix:@"\n"]) text = [text stringByAppendingString:@"x"];
    CGFloat wrapWidth = AGInputFieldWidth - AGTextViewHorizontalPadding;
    CGSize size = [text sizeWithFont:field.font constrainedToSize:CGSizeMake(wrapWidth, CGFLOAT_MAX) lineBreakMode:NSLineBreakByWordWrapping];
    NSUInteger lines = (NSUInteger)ceilf(size.height / lineHeight);
    if (lines < 1) lines = 1;
    if (lines > AGInputMaxLines) lines = AGInputMaxLines;

    CGFloat fieldHeight = AGInputFieldChrome + lineHeight * (CGFloat)lines;
    CGFloat toolbarHeight = fieldHeight + AGInputToolbarMargin;
    if (fabsf((float)(toolbarHeight - self.inputToolbarHeight)) < 0.5f) return;
    self.inputToolbarHeight = toolbarHeight;

    void (^apply)(void) = ^{
        self.inputContainer.frame = CGRectMake(0.0f, 0.0f, AGInputFieldWidth, fieldHeight);
        [self layoutForCurrentBounds];
        [self.toolbar setNeedsLayout];
        [self.toolbar layoutIfNeeded];
    };
    if (animated) [UIView animateWithDuration:0.15 animations:apply];
    else apply();
    // Keep the caret line in view once the box stops growing.
    if (lines == AGInputMaxLines && field.selectedRange.length == 0) [field scrollRangeToVisible:field.selectedRange];
}

- (void)dismissKeyboard { [self.inputField resignFirstResponder]; }
- (void)handleViewTap:(UITapGestureRecognizer *)sender { [self dismissKeyboard]; }
- (void)showConversations { AGConversationsViewController *controller = [[[AGConversationsViewController alloc] init] autorelease]; controller.delegate = self; [self.navigationController pushViewController:controller animated:YES]; }
- (void)showSettings { AGSettingsViewController *controller = [[[AGSettingsViewController alloc] init] autorelease]; [self.navigationController pushViewController:controller animated:YES]; }
- (void)conversationsViewControllerDidRequestNewChat:(AGConversationsViewController *)controller { [self.navigationController popViewControllerAnimated:YES]; [self resetToNewConversation]; }

- (void)conversationsViewController:(AGConversationsViewController *)controller didSelectConversation:(AGConversation *)conversation {
    [self.navigationController popViewControllerAnimated:YES];
    if (conversation == nil) return;
    [self openConversationWithIdentifier:conversation.uuid];
}

/// Switching chats stops the agent (see stopRunningRequest). The Chats list only carries
/// metadata, so the real transcript is loaded here.
- (BOOL)openConversationWithIdentifier:(NSString *)identifier {
    AGConversation *full = [AGConversationStore conversationWithIdentifier:identifier];
    if (full == nil) return NO;   // nothing changes, a running task keeps running
    [self stopRunningRequest];

    self.currentConversationIdentifier = full.uuid;
    [AGConversationStore setCurrentConversationIdentifier:full.uuid];
    [self.allMessages removeAllObjects];
    [self.allMessages addObjectsFromArray:full.messages];
    [self rebuildLog];
    [[NSNotificationCenter defaultCenter] postNotificationName:AGWebConversationChangedNotification object:nil];
    return YES;
}

#pragma mark - Web page bridge (main thread; see AGWebBridge.h)

- (NSDictionary *)webSnapshotKnownConversation:(NSString *)known fromIndex:(NSUInteger)index {
    NSUInteger total = [self.allMessages count];
    BOOL reset = (![known isKindOfClass:[NSString class]] || ![known isEqualToString:self.currentConversationIdentifier] || index > total);
    NSUInteger start = reset ? (total > 150 ? total - 150 : 0) : index;   // a reset sends the newest 150 only
    NSMutableArray *list = [NSMutableArray array];
    for (NSUInteger i = start; i < total; i++) {
        AGMessage *message = [self.allMessages objectAtIndex:i];
        [list addObject:[AGWebAPI dictionaryForMessage:message index:i displayText:[AGMessageRenderer displayTextForMessage:message]]];
    }
    return [NSDictionary dictionaryWithObjectsAndKeys:
        self.currentConversationIdentifier ?: @"", @"conversation",
        [NSNumber numberWithBool:reset], @"reset",
        [NSNumber numberWithUnsignedInteger:total], @"total",
        list, @"messages",
        [NSNumber numberWithBool:self.requestInFlight], @"running",
        [NSNumber numberWithBool:[AGChatClient isAgentModeEnabled]], @"agent",
        [AGProviderConfig providerDisplayName] ?: @"", @"provider",
        [AGProviderConfig configuredChatModel] ?: @"", @"model", nil];
}

- (BOOL)webSendText:(NSString *)text error:(NSString **)error {
    if (self.requestInFlight) {
        if (error) *error = @"The agent is busy. Wait for it to finish, or press Stop.";
        return NO;
    }
    [self submitUserText:text];
    return YES;
}

- (void)webStop { [self stopRunningRequest]; }
- (void)webStartNewConversation { [self resetToNewConversation]; }
- (BOOL)webOpenConversation:(NSString *)identifier { return [self openConversationWithIdentifier:identifier]; }

- (void)apiResponseReceived:(NSNotification *)notification {
    AGMessage *message = [notification object];
    if (![message isKindOfClass:[AGMessage class]]) return;
    // Ignore output of a run that was stopped or replaced (e.g. the user switched chats).
    NSNumber *run = [[notification userInfo] objectForKey:AGAPIRunUserInfoKey];
    if (run != nil && [run unsignedIntegerValue] != [AGChatClient currentRunID]) return;

    [self addMessage:message];
    [self persistCurrentConversation];
}

- (void)apiStatusDidChange:(NSNotification *)notification {
    NSNumber *run = [[notification userInfo] objectForKey:AGAPIRunUserInfoKey];
    if (run != nil && [run unsignedIntegerValue] != [AGChatClient currentRunID]) return;
    self.requestInFlight = [[notification object] boolValue];
    [self updateSendButtonTitle];
}

- (void)terminalModeChanged:(NSNotification *)notification {
    [self updateThemeStyling];
    self.lastTerminalState = [AGChatClient isTerminalModeEnabled];
    if ([self.allMessages count] > 0) [self rebuildLog];
}

- (void)markdownModeChanged:(NSNotification *)notification {
    self.lastMarkdownState = [AGChatClient isMarkdownEnabled];
    if ([self.allMessages count] > 0) [self rebuildLog];
}

- (void)agentModeChanged:(NSNotification *)notification {
    [self updateThemeStyling];
}

- (void)keyboardWillShow:(NSNotification *)notification {
	CGRect keyboardFrame = [[[notification userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
	id durationObj = [[notification userInfo] objectForKey:UIKeyboardAnimationDurationUserInfoKey];
	NSTimeInterval duration = [durationObj respondsToSelector:@selector(doubleValue)] ? [durationObj doubleValue] : 0.25;
	self.keyboardOverlapHeight = self.view.bounds.size.height - [self.view convertRect:keyboardFrame fromView:nil].origin.y;
	[UIView animateWithDuration:duration animations:^{ 
        [self layoutForCurrentBounds]; 
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
	id durationObj = [[notification userInfo] objectForKey:UIKeyboardAnimationDurationUserInfoKey];
	NSTimeInterval duration = [durationObj respondsToSelector:@selector(doubleValue)] ? [durationObj doubleValue] : 0.25;
	[UIView animateWithDuration:duration animations:^{ self.keyboardOverlapHeight = 0.0f; [self layoutForCurrentBounds]; }];
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[_chatTextView release]; [_toolbar release]; [_inputField release]; [_inputBackdrop release]; [_inputContainer release]; [_sendButton release]; [_messages release]; [_allMessages release]; [_currentConversationIdentifier release];
	[_fullChatAttributedString release];
	[_segmentLengths release]; [_segmentHeights release];
	[_tapGesture release];
	[super dealloc];
}

@end
