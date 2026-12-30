#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Private SAObjects interfaces used to read speech recognition and push Siri utterances
@interface SASToken : NSObject
@property (nonatomic, copy, nullable) NSString *text;
@end

@interface SASInterpretation : NSObject
@property (nonatomic, copy, nullable) NSArray<SASToken *> *tokens;
@end

@interface SASPhrase : NSObject
@property (nonatomic, copy, nullable) NSArray<SASInterpretation *> *interpretations;
@end

@interface SASRecognition : NSObject
@property (nonatomic, copy, nullable) NSArray<SASPhrase *> *phrases;
@end

@interface SASSpeechRecognized : NSObject
@property (nonatomic, strong, nullable) SASRecognition *recognition;
@end

@interface AceObject : NSObject
@property (nonatomic, copy, nullable) NSString *aceId;
@property (nonatomic, copy, nullable) NSString *refId;
@end

@interface SABaseCommand : AceObject
@end

@interface SABaseClientBoundCommand : SABaseCommand
@end

@interface SAAceView : AceObject
@end

@interface SAUIAssistantUtteranceView : SAAceView
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, copy, nullable) NSString *speakableText;
@end

@interface SAUIAddViews : SABaseClientBoundCommand
@property (nonatomic, copy, nullable) NSString *dialogPhase;
@property (nonatomic, copy, nullable) NSString *displayTarget;
@property (nonatomic, copy, nullable) NSArray<SAAceView *> *views;
@end

// Private AssistantServices interface hooked by Orion
@interface AFConnection : NSObject
- (void)_tellSpeechDelegateSpeechRecognized:(SASSpeechRecognized *)recognition;
- (void)_handleCommand:(id)command reply:(id)reply;
- (void)_invokeRequestTimeoutForReason:(id)reason;
- (void)startRequestWithText:(NSString *)text;
@end

// Objective-C helpers for rootless paths, MobileGestalt UDID, and installed app launching
@interface ObjCBridge : NSObject
+ (nullable NSString *)getUDID;
+ (NSString *)getRootPath:(NSString *)path;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)installedApplications;
+ (BOOL)openApplicationWithBundleID:(NSString *)bundleID;
+ (BOOL)runSafely:(void (NS_NOESCAPE ^)(void))block error:(NSError * _Nullable * _Nullable)error;
@end

NS_ASSUME_NONNULL_END
