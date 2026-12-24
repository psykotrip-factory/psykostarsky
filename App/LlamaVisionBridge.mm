#import "LlamaVisionBridge.h"
#import <llama/llama.h>
#import <llama/mtmd.h>
#import <llama/mtmd-helper.h>

#include <string>
#include <vector>
#include <algorithm>

static NSError *LlamaBridgeError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ai.stardive.llama"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation LlamaVisionEngine {
    dispatch_queue_t _queue;
    struct llama_model *_model;
    struct llama_context *_ctx;
    mtmd_context *_mtmd;
    BOOL _loaded;
    NSString *_loadedPath;
}

+ (LlamaVisionEngine *)shared {
    static LlamaVisionEngine *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LlamaVisionEngine alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("ai.stardive.llama.engine", DISPATCH_QUEUE_SERIAL);
        _model = nullptr;
        _ctx = nullptr;
        _mtmd = nullptr;
        _loaded = NO;
        _loadedPath = nil;
        llama_backend_init();
    }
    return self;
}

- (BOOL)isLoaded {
    @synchronized (self) {
        return _loaded;
    }
}

- (NSString *)loadedModelPath {
    @synchronized (self) {
        return _loadedPath;
    }
}

- (void)_unloadLocked {
    if (_mtmd) {
        mtmd_free(_mtmd);
        _mtmd = nullptr;
    }
    if (_ctx) {
        llama_free(_ctx);
        _ctx = nullptr;
    }
    if (_model) {
        llama_model_free(_model);
        _model = nullptr;
    }
    @synchronized (self) {
        _loaded = NO;
        _loadedPath = nil;
    }
}

- (void)unload {
    dispatch_sync(_queue, ^{
        [self _unloadLocked];
    });
}

- (BOOL)loadModelAtPath:(NSString *)modelPath
             mmprojPath:(NSString *)mmprojPath
                  error:(NSError * _Nullable * _Nullable)error {
    __block BOOL ok = NO;
    __block NSError *localErr = nil;

    dispatch_sync(_queue, ^{
        if (self->_loaded && [self->_loadedPath isEqualToString:modelPath]) {
            ok = YES;
            return;
        }
        [self _unloadLocked];

        struct llama_model_params mparams = llama_model_default_params();
        mparams.n_gpu_layers = 99;
        self->_model = llama_model_load_from_file(modelPath.UTF8String, mparams);
        if (!self->_model) {
            localErr = LlamaBridgeError(1, @"Impossible de charger le modèle GGUF local.");
            return;
        }

        struct llama_context_params cparams = llama_context_default_params();
        cparams.n_ctx = 4096;
        cparams.n_batch = 512;
        cparams.n_ubatch = 256;
        cparams.n_threads = (int32_t)std::max(1, std::min(4, (int)[NSProcessInfo processInfo].processorCount - 1));
        cparams.n_threads_batch = cparams.n_threads;

        self->_ctx = llama_init_from_model(self->_model, cparams);
        if (!self->_ctx) {
            [self _unloadLocked];
            localErr = LlamaBridgeError(2, @"Impossible d'initialiser le contexte llama.cpp (mémoire insuffisante ?).");
            return;
        }

        struct mtmd_context_params vparams = mtmd_context_params_default();
        vparams.use_gpu = true;
        vparams.print_timings = false;
        vparams.n_threads = cparams.n_threads;
        vparams.warmup = false;
        self->_mtmd = mtmd_init_from_file(mmprojPath.UTF8String, self->_model, vparams);
        if (!self->_mtmd) {
            [self _unloadLocked];
            localErr = LlamaBridgeError(3, @"Impossible de charger le projecteur vision (mmproj).");
            return;
        }

        @synchronized (self) {
            self->_loaded = YES;
            self->_loadedPath = [modelPath copy];
        }
        ok = YES;
    });

    if (!ok && error) {
        *error = localErr;
    }
    return ok;
}

- (BOOL)generateWithPrompt:(NSString *)prompt
                 imageJPEG:(NSData *)imageJPEG
                 maxTokens:(NSInteger)maxTokens
                   onToken:(void (^)(NSString *piece))onToken
              shouldCancel:(BOOL (^)(void))shouldCancel
                     error:(NSError * _Nullable * _Nullable)error {
    __block BOOL ok = NO;
    __block NSError *localErr = nil;

    dispatch_sync(_queue, ^{
        if (!self->_loaded || !self->_ctx || !self->_model || !self->_mtmd) {
            localErr = LlamaBridgeError(4, @"Modèle embarqué non chargé.");
            return;
        }

        llama_memory_clear(llama_get_memory(self->_ctx), true);

        const char *marker = mtmd_default_marker();
        NSString *markerStr = marker ? [NSString stringWithUTF8String:marker] : @"<__media__>";
        NSString *formattedPrompt = prompt;
        BOOL hasImage = (imageJPEG != nil && imageJPEG.length > 0);
        if (hasImage) {
            formattedPrompt = [prompt stringByReplacingOccurrencesOfString:@"<image>" withString:markerStr];
        } else {
            formattedPrompt = [prompt stringByReplacingOccurrencesOfString:@"<image>" withString:@""];
        }

        mtmd_bitmap *bitmap = nullptr;
        if (hasImage) {
            struct mtmd_helper_init_opt opt = mtmd_helper_init_opt_default();
            struct mtmd_helper_bitmap_wrapper wrap = mtmd_helper_bitmap_init_from_buf(
                self->_mtmd,
                (const unsigned char *)imageJPEG.bytes,
                imageJPEG.length,
                false,
                opt
            );
            bitmap = wrap.bitmap;
            if (!bitmap) {
                localErr = LlamaBridgeError(5, @"Décodage de la capture JPEG impossible pour SmolVLM.");
                return;
            }
        }

        std::string promptUTF8 = formattedPrompt.UTF8String ?: "";
        struct mtmd_input_text inp = {};
        inp.text = promptUTF8.c_str();
        inp.text_len = promptUTF8.size();
        inp.add_special = true;
        inp.parse_special = true;

        mtmd_input_chunks *chunks = mtmd_input_chunks_init();
        const mtmd_bitmap *bitmaps[1] = { bitmap };
        int32_t tokRes = mtmd_tokenize(
            self->_mtmd,
            chunks,
            &inp,
            bitmap ? bitmaps : nullptr,
            bitmap ? 1 : 0
        );
        if (bitmap) {
            mtmd_bitmap_free(bitmap);
            bitmap = nullptr;
        }
        if (tokRes != 0) {
            mtmd_input_chunks_free(chunks);
            localErr = LlamaBridgeError(6, [NSString stringWithFormat:@"Tokenisation vision échouée (%d).", tokRes]);
            return;
        }

        llama_pos nPast = 0;
        int32_t evalRes = mtmd_helper_eval_chunks(
            self->_mtmd,
            self->_ctx,
            chunks,
            0,
            0,
            512,
            true,
            &nPast
        );
        mtmd_input_chunks_free(chunks);
        if (evalRes != 0) {
            localErr = LlamaBridgeError(7, [NSString stringWithFormat:@"Évaluation multimodale échouée (%d).", evalRes]);
            return;
        }

        const struct llama_vocab *vocab = llama_model_get_vocab(self->_model);
        struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
        struct llama_sampler *smpl = llama_sampler_chain_init(sparams);
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());

        char buf[256];
        for (NSInteger i = 0; i < maxTokens; ++i) {
            if (shouldCancel && shouldCancel()) {
                break;
            }
            llama_token tok = llama_sampler_sample(smpl, self->_ctx, -1);
            if (llama_vocab_is_eog(vocab, tok)) {
                break;
            }
            int32_t n = llama_token_to_piece(vocab, tok, buf, (int32_t)sizeof(buf) - 1, 0, true);
            if (n > 0) {
                buf[n] = '\0';
                NSString *piece = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
                if (piece && piece.length > 0 && onToken) {
                    onToken(piece);
                }
            }
            struct llama_batch batch = llama_batch_get_one(&tok, 1);
            if (llama_decode(self->_ctx, batch) != 0) {
                break;
            }
        }

        llama_sampler_free(smpl);
        ok = YES;
    });

    if (!ok && error) {
        *error = localErr;
    }
    return ok;
}

@end
