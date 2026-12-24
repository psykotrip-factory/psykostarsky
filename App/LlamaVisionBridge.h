#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LlamaVisionEngine : NSObject

@property (class, readonly, nonatomic) LlamaVisionEngine *shared;
@property (readonly, atomic) BOOL isLoaded;
@property (readonly, atomic, copy, nullable) NSString *loadedModelPath;

- (BOOL)loadModelAtPath:(NSString *)modelPath
             mmprojPath:(NSString *)mmprojPath
                  error:(NSError * _Nullable * _Nullable)error;

- (void)unload;

- (BOOL)generateWithPrompt:(NSString *)prompt
                 imageJPEG:(nullable NSData *)imageJPEG
                 maxTokens:(NSInteger)maxTokens
                   onToken:(void (^)(NSString *piece))onToken
              shouldCancel:(BOOL (^)(void))shouldCancel
                     error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
