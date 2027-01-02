//
//  PerlCtrl.m
//  Camel Bones - a bare-bones Perl bridge for Objective-C
//  Originally written for ShuX
//
//  Copyright (c) 2002 Sherm Pendley. All rights reserved.
//

#import "AppMain.h"

#import "PerlCtrl.h"
#include "../core/ios_interpreter.h"
#include "../core/ios_interpreter_io.h"
#include "../core/ios_perlio.h"

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

@interface PerlCtrl (DummyThread)
- (void) dummyThread: (id)dummy;
@end

static void
PerlCtrl_xs_init(pTHX)
{
    xs_init(aTHX);

    PerlCtrl *controller = [PerlCtrl getPerlCtrlFromPerlInterpreter:PERL_GET_CONTEXT];
    NSString *resourcePath = [[NSBundle mainBundle] resourcePath];
    if (controller == nil || controller.perlVersionString == nil || resourcePath == nil)
        croak("Cannot determine iOS Perl runtime path");

    NSString *runtimePath = [NSString stringWithFormat:@"%@/perl5/%@/darwin-thread-multi-2level",
                             resourcePath, controller.perlVersionString];
    SV *path = get_sv("DynaLoader::ios_runtime_path", GV_ADD);
    if (path == NULL || runtimePath.UTF8String == NULL)
        croak("Cannot initialize iOS Perl runtime path");
    sv_setpv(path, runtimePath.UTF8String);
    SvREADONLY_on(path);
}

@implementation PerlCtrl

@synthesize PerlCtrlInterpreter = _PerlCtrlInterpreter;

static int
destructPerlInterpreter(PerlInterpreter *interpreter)
{
    dTHXa(interpreter);
    dJMPENV;
    int status;

    JMPENV_PUSH(status);
    if (status == 0) {
        status = perl_destruct(interpreter);
    } else if (PL_statusvalue != 0) {
        status = PL_statusvalue;
    } else {
        status = STATUS_EXIT;
    }
    JMPENV_POP;

    return status;
}

static NSMutableDictionary * perlInstanceDict = nil;
static Boolean perlInitialized = false;

+ (void) initPerlInstanceDictionary: (NSMutableDictionary *) dictionary {
    @synchronized([PerlCtrl class]) {
        // prevent xs call to overwrite the perl instance dict when running from app
        if (!perlInstanceDict) {
            perlInstanceDict = dictionary;
        }
    }
}

+ (void) clearPerlInstanceDictionary: (NSMutableDictionary *) dictionary {
    @synchronized([PerlCtrl class]) {
        if (dictionary == perlInstanceDict)
            perlInstanceDict = nil;
    }
}

+ (NSMutableDictionary *) getPerlInstanceDictionary {
    @synchronized([PerlCtrl class]) {
        return perlInstanceDict;
    }
}

+ (void) initializePerl {
    @synchronized([PerlCtrl class]) {
        char *dummy_perl_env[1] = { NULL };
        int nargs = 0;
        char *emb[] = {};

#if defined(PERL_SYS_INIT3) && !defined(MYMALLOC)
        /* only call this the first time through, as per perlembed man page */
        PERL_SYS_INIT3(&nargs, (char ***) &emb, (char***)&dummy_perl_env);
#endif
        perlInitialized = 1;
    }
}

+ (void) destroyPerl {
    PERL_SYS_TERM();
    perlInitialized = 0;
}

+ (PerlCtrl *) getPerlCtrlFromPerlInterpreter: (PerlInterpreter *) perlInterpreter {
    @synchronized([PerlCtrl class]) {
        PerlCtrl * result = [[PerlCtrl getPerlInstanceDictionary] valueForKey:[NSString stringWithFormat:@"%llx", (unsigned long long) perlInterpreter]];
        return result;
    }
}

+ (void) setPerlCtrl:(PerlCtrl *) cbperl forPerlInterpreter:(PerlInterpreter *) perlInterpreter {
    @synchronized([PerlCtrl class]) {
        NSAssert ([PerlCtrl getPerlInstanceDictionary] != NULL, @"perl2PerlCtrlDict is NULL");
        [[PerlCtrl getPerlInstanceDictionary] setObject:cbperl forKey:[NSString stringWithFormat:@"%llx", (unsigned long long) perlInterpreter]];
    }
}

+ (PerlInterpreter *) getPerlInterpreter {
    @synchronized([PerlCtrl class]) {
#if DEBUG
        void * vp = PERL_GET_CONTEXT;
        NSAssert(vp != NULL, @"getPerlInterpreter returning null...");
        return vp;
#else
        return PERL_GET_CONTEXT;
#endif
    }
}

- (void) dealloc
{
    @synchronized([PerlCtrl class]) {
        [super dealloc];
    };
}

- (NSArray *) getDirsInPerl5Dir {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString * bundlePath  = [[NSBundle mainBundle] resourcePath];
    if (bundlePath == nil) return nil;
    NSURL *directoryURL = [NSURL fileURLWithPath:bundlePath isDirectory:YES];
    NSURL *perl5URL = [directoryURL URLByAppendingPathComponent:@"perl5"];
    // TODO handle error
    return [fileManager contentsOfDirectoryAtPath:perl5URL.path error: nil];
}

- (NSArray *) getDefaultPerlIncludes {
    NSString * bundlePath                   = [[NSBundle mainBundle] resourcePath];
    self.perlVersionString = nil;
    NSArray * perl5Dirs = [self getDirsInPerl5Dir];

    if (!perl5Dirs.count) return nil;
    
    for (id input in perl5Dirs) {
        NSString * exp = @"^(5\\.\\d+\\.\\d+)$";
        NSError * error = nil;
         NSRegularExpression * regex = [NSRegularExpression regularExpressionWithPattern:exp options:0 error:&error];

         if (error) {
             // TODO
//             [self showDialog:@"Error" withMessage:[NSString stringWithFormat:@"Regex failed with input : %@", input]];
//             return @"";
         }

         NSUInteger numberOfMatches = [regex numberOfMatchesInString:input options:0 range:NSMakeRange(0, [input length])];
         if (!numberOfMatches) continue;
         self.perlVersionString = input;
    }

    if (self.perlVersionString == nil) return nil;
    NSString * incCaches = [NSString stringWithFormat:@"-I%@/Library/Caches", bundlePath];
    NSString * inc1 = [NSString stringWithFormat:@"-I%@/perl5/%@", bundlePath, self.perlVersionString];
    NSString * inc2 = [NSString stringWithFormat:@"-I%@/perl5/%@/darwin-thread-multi-2level", bundlePath, self.perlVersionString];
    NSString * inc3 = [NSString stringWithFormat:@"-I%@/perl5/site_perl/%@", bundlePath, self.perlVersionString];
    NSString * inc4 = [NSString stringWithFormat:@"-I%@/perl5/site_perl/%@/darwin-thread-multi-2level", bundlePath, self.perlVersionString];

    return [NSArray arrayWithObjects: incCaches, inc1, inc2, inc3, inc4,  nil];
}

- (void) initWithFileName:(NSString*)fileName withAbsolutePwd:(NSString*)pwd withDebugger:(Boolean)debuggerEnabled withOptions:(NSArray *) options withArguments:(NSArray *) arguments error:(NSError **)error completion:(PerlCompletionBlock)completion
{
    [self initWithFileName:fileName withAbsolutePwd:pwd withDebugger:debuggerEnabled
        withOptions:options withArguments:arguments withStdinBytes:nil
        withProgramName:nil withInputFD:-1 withOutputFD:-1 withErrorFD:-1
        error:error completion:completion];
}

- (void) initWithFileName:(NSString*)fileName withAbsolutePwd:(NSString*)pwd withDebugger:(Boolean)debuggerEnabled withOptions:(NSArray *) options withArguments:(NSArray *) arguments withStdinBytes:(NSData *)stdinBytes error:(NSError **)error completion:(PerlCompletionBlock)completion
{
    [self initWithFileName:fileName withAbsolutePwd:pwd withDebugger:debuggerEnabled
        withOptions:options withArguments:arguments withStdinBytes:stdinBytes
        withProgramName:nil withInputFD:-1 withOutputFD:-1 withErrorFD:-1
        error:error completion:completion];
}

- (void) initWithFileName:(NSString*)fileName withAbsolutePwd:(NSString*)pwd withDebugger:(Boolean)debuggerEnabled withOptions:(NSArray *) options withArguments:(NSArray *) arguments withStdinBytes:(NSData *)stdinBytes withProgramName:(NSString *)programName error:(NSError **)error completion:(PerlCompletionBlock)completion
{
    [self initWithFileName:fileName withAbsolutePwd:pwd withDebugger:debuggerEnabled
        withOptions:options withArguments:arguments withStdinBytes:stdinBytes
        withProgramName:programName withInputFD:-1 withOutputFD:-1 withErrorFD:-1
        error:error completion:completion];
}

-(void) initWithFileName:(NSString*)fileName withAbsolutePwd:(NSString*)pwd withDebugger:(Boolean)debuggerEnabled withOptions:(NSArray *) options withArguments:(NSArray *) arguments withInputFD:(int)inputFD withOutputFD:(int)outputFD withErrorFD:(int)errorFD error:(NSError **)error completion:(PerlCompletionBlock)completion
{
    [self initWithFileName:fileName withAbsolutePwd:pwd withDebugger:debuggerEnabled
        withOptions:options withArguments:arguments withStdinBytes:nil
        withProgramName:nil withInputFD:inputFD withOutputFD:outputFD
        withErrorFD:errorFD error:error completion:completion];
}

- (void) initWithFileName:(NSString*)fileName withAbsolutePwd:(NSString*)pwd withDebugger:(Boolean)debuggerEnabled withOptions:(NSArray *) options withArguments:(NSArray *) arguments withStdinBytes:(NSData *)stdinBytes withProgramName:(NSString *)programName withInputFD:(int)inputFD withOutputFD:(int)outputFD withErrorFD:(int)errorFD error:(NSError **)error completion:(PerlCompletionBlock)completion
{
@autoreleasepool
{
    int embSize = 0;
    int dirChanged = -1;
    char perlProgramName[] = "./perl";
    char *emb[128] = { NULL };
    int result = 0;
    bool usesPerlDebugger = debuggerEnabled;

    @synchronized([PerlCtrl class])
    {
        NSArray * perlIncludes = [self getDefaultPerlIncludes];
        if (perlIncludes.count == 0) {
            NSString *reason = @"Cannot determine iOS Perl runtime path";
            *error = [[NSError alloc] initWithDomain:@"dev.perla.init" code:01
                userInfo:@{ @"reason": reason, NSLocalizedDescriptionKey: reason }];
            if (completion) completion(1);
            return;
        }

        NSURL * filePathUrl = fileName ? [NSURL fileURLWithPath: fileName] : nil;
        NSURL * dirPath = [filePathUrl URLByDeletingLastPathComponent];
        NSString * dirToChange = nil;
        if (pwd && pwd.length > 0) {
            dirToChange = pwd;
        } else if (dirPath && (!fileName || ![fileName hasSuffix:@"debug_client.pl"])) {
            dirToChange = dirPath.path;
        }

        if (dirToChange) {
            dirChanged = chdir(dirToChange.UTF8String);
            if (dirChanged < 0) {
                NSString * errm = [NSString stringWithFormat: @"Cannot chdir: %@", dirToChange];
                * error = [[NSError alloc] initWithDomain:@"dev.perla.init" code:01 userInfo:@{@"reason": errm}];
                return;
            }
        }

        if (fileName) {
            if (dirPath) {
                NSString * pwdEnv = [NSString stringWithFormat:@"PWD=%@", dirPath.path];
                setenv("PWD", pwdEnv.UTF8String, 1);
            }
        }
        if (programName != nil) {
            const char *name = programName.UTF8String;
            if (name == NULL) {
                NSString *reason = @"Cannot encode the Perl program name";
                *error = [[NSError alloc] initWithDomain:@"dev.perla.init" code:01
                    userInfo:@{ @"reason": reason, NSLocalizedDescriptionKey: reason }];
                if (completion) completion(1);
                return;
            }
            NSMutableData *nameStorage = [NSMutableData dataWithBytes:name length:strlen(name) + 1];
            emb[embSize++] = [nameStorage mutableBytes];
        } else {
            emb[embSize++] = perlProgramName;
        }

        for (NSString * perlInclude in perlIncludes){
            if (perlInclude != nil)
                emb[embSize++] = (char *)[perlInclude UTF8String];
        }
        emb[embSize++] = "-MDynaLoader";

        if (options != nil){
            for (NSString * option in options)
            {
                if (option != nil)
                {
                    if ([option isKindOfClass: [NSNumber class]])
                    {
                        option = [(NSNumber *)option stringValue];
                        emb[embSize++] = (char *)[option UTF8String];
                    }
                    else if ([option isKindOfClass: [NSString class]])
                    {
                        if ([option hasPrefix:@"-d:"] && option.length > 3) {
                            usesPerlDebugger = true;
                            NSString *debuggerModule = [option substringFromIndex:3];
                            if ([debuggerModule hasPrefix:@"-"]) {
                                debuggerModule = [NSString stringWithFormat:@"-M-Devel::%@",
                                    [debuggerModule substringFromIndex:1]];
                            } else {
                                debuggerModule = [NSString stringWithFormat:@"-MDevel::%@",
                                    debuggerModule];
                            }
                            emb[embSize++] = "-d";
                            emb[embSize++] = (char *)[debuggerModule UTF8String];
                        } else {
                            emb[embSize++] = (char *)[option UTF8String];
                        }
                    }
                    else if ([option isKindOfClass: [NSArray class]])
                    {
                        for (NSString * opt in option)
                        {
                            emb[embSize++] = (char *)[opt UTF8String];
                        }
                    }
                }
            }
        }

        if (fileName) {
            if ( debuggerEnabled ) {
                emb[embSize++] = "-d";
            }
            emb[embSize++] = (char *)[fileName UTF8String];
        }

        if (arguments != nil){
            for (NSString * argument in arguments) {
                if (argument != nil)
                    emb[embSize++] = (char *)[argument UTF8String];
            }
        }

        // No, create one and retain it

        Perl_ios_interpreter_lock_creation();
        if ((self = [super init]))
        {
            if (!perlInitialized)
            {
                [PerlCtrl initializePerl];
            }

            _PerlCtrlInterpreter = perl_alloc();

            if(_PerlCtrlInterpreter == NULL)
            {
                Perl_ios_interpreter_unlock_creation();
                * error = [[NSError alloc] initWithDomain:@"dev.perla.init" code:01 userInfo:@{@"reason": @"Cannot initialize perl interpreter"}];
                [self cleanUp];
                return;
            }
            else
            {
                PERL_SET_CONTEXT(_PerlCtrlInterpreter);
            }

            [PerlCtrl setPerlCtrl:self forPerlInterpreter:_PerlCtrlInterpreter];

            PL_perl_destruct_level = 1;
            @try
            {
                perl_construct(_PerlCtrlInterpreter);
                PL_origalen = 1;
                PL_exit_flags |= PERL_EXIT_DESTRUCT_END;
            }
            @catch (NSException * exception )
            {
                Perl_ios_interpreter_unlock_creation();
                *error = [[NSError alloc] initWithDomain:@"dev.perla.construct"
                    code:03
                    userInfo:@{@"reason": [exception description]}];
                return;
            }
            _PerlCtrlPreviousIdentity = Perl_ios_interpreter_current();
            _PerlCtrlIdentity = Perl_ios_interpreter_register(
                _PerlCtrlInterpreter,
                _PerlCtrlPreviousIdentity,
                _PerlCtrlPreviousIdentity == NULL
                    ? PERL_IOS_INTERPRETER_ROOT
                    : PERL_IOS_INTERPRETER_RUNPERL);
            if (_PerlCtrlIdentity == NULL) {
                Perl_ios_interpreter_unlock_creation();
                *error = [[NSError alloc] initWithDomain:@"dev.perla.init"
                    code:02
                    userInfo:@{@"reason": @"Cannot register Perl interpreter"}];
                [self cleanUp];
                return;
            }
            Perl_ios_interpreter_set_thread(
                _PerlCtrlIdentity, pthread_self());
            Perl_ios_interpreter_set_current(_PerlCtrlIdentity);

            Perl_ios_io_context *ioContext =
                Perl_ios_io_context_create();
            if (ioContext == NULL
                || Perl_ios_interpreter_set_io_context(
                    _PerlCtrlIdentity, ioContext) < 0
                || (inputFD >= 0
                    && Perl_ios_io_context_set_fd(
                        ioContext, PERL_IOS_IO_STDIN, inputFD) < 0)
                || (outputFD >= 0
                    && Perl_ios_io_context_set_fd(
                        ioContext, PERL_IOS_IO_STDOUT, outputFD) < 0)
                || (errorFD >= 0
                    && Perl_ios_io_context_set_fd(
                        ioContext, PERL_IOS_IO_STDERR, errorFD) < 0)
                || Perl_ios_perlio_attach(
                    aTHX_ ioContext) < 0) {
                Perl_ios_io_context_release(ioContext);
                Perl_ios_interpreter_unlock_creation();
                *error = [[NSError alloc] initWithDomain:@"dev.perla.io"
                    code:01
                    userInfo:@{ @"reason": @"Cannot initialize interpreter IO" }];
                [self cleanUp];
                return;
            }
            Perl_ios_io_context_release(ioContext);

        } else {
            // Wonder what happened here?
            Perl_ios_interpreter_unlock_creation();
            return;
        }
        bool installedDebuggerOptions = false;
        bool parseRaisedException = false;
        if (usesPerlDebugger && getenv("PERLDB_OPTS") == NULL) {
            setenv("PERLDB_OPTS", "ReadLine=0 NonStop=1 noTTY=1", 1);
            installedDebuggerOptions = true;
        }
        @try {
            PERL_SET_CONTEXT(_PerlCtrlInterpreter);
            result = perl_parse(_PerlCtrlInterpreter, PerlCtrl_xs_init, embSize, emb, (char **)NULL);
        }
        @catch (NSException * exception ){
           * error = [[NSError alloc] initWithDomain:@"dev.perla.parse" code:03 userInfo:@{@"reason":[NSString stringWithFormat:@"%@", [exception description]]}];
           parseRaisedException = true;
        }
        if (installedDebuggerOptions)
            unsetenv("PERLDB_OPTS");
        Perl_ios_interpreter_unlock_creation();
        if (parseRaisedException)
            return;
    }

    if (result == 0 && stdinBytes != nil && stdinBytes.length > 0) {
        PERL_SET_CONTEXT(_PerlCtrlInterpreter);
        PerlIO *stdinStream = PerlIO_stdin();
        AV *stdinLayers = PerlIO_get_layers(aTHX_ stdinStream);
        SV **layerName = av_fetch(stdinLayers, 0, 0);
        SV **layerArgument = av_fetch(stdinLayers, 1, 0);
        bool reapplyEncoding = layerName != NULL
            && strEQ(SvPV_nolen(*layerName), "encoding")
            && layerArgument != NULL && SvOK(*layerArgument);
        SV *encodingLayers = NULL;

        if (reapplyEncoding) {
            encodingLayers = newSVpvs(":encoding(");
            sv_catsv(encodingLayers, *layerArgument);
            sv_catpvs(encodingLayers, ")");
            PerlIO_pop(aTHX_ stdinStream);
        }

        SV *stdinScalar = newSVpvn([stdinBytes bytes], [stdinBytes length]);
        SV *stdinReference = newRV_noinc(stdinScalar);
        PerlIO_funcs *scalarLayer = PerlIO_find_layer(aTHX_ "scalar", 6, 1);
        PerlIO *installedStream = scalarLayer != NULL
            ? PerlIO_push(aTHX_ stdinStream,
                PERLIO_FUNCS_CAST(scalarLayer), "r", stdinReference)
            : NULL;
        bool stdinOpened = installedStream != NULL;
        if (stdinOpened && reapplyEncoding)
            stdinOpened = PerlIO_apply_layers(aTHX_ stdinStream, NULL,
                SvPV_nolen(encodingLayers)) == 0;
        SvREFCNT_dec(encodingLayers);
        SvREFCNT_dec(stdinReference);
        SvREFCNT_dec(stdinLayers);
        if (!stdinOpened) {
            *error = [[NSError alloc] initWithDomain:@"dev.perla.stdin"
                code:01 userInfo:@{ @"reason": @"Cannot install memory-backed STDIN" }];
            result = 1;
        }
    }

    if (result == 0) {
        @try {
            PERL_SET_CONTEXT(_PerlCtrlInterpreter);
            result = perl_run(_PerlCtrlInterpreter);
        } @catch (NSException *exception) {
            * error = [[NSError alloc] initWithDomain:@"dev.perla.run" code:05 userInfo:@{@"reason":[NSString stringWithFormat:@"Unspecified error\n"]}];
        }
    }

    NSString *perlErrorReason = nil;
    if (result != 0 && PL_errgv != NULL && SvTRUE(ERRSV))
        perlErrorReason = [NSString stringWithUTF8String:SvPV_nolen(ERRSV)];
    else if (result != 0 && PL_errgv == NULL)
        perlErrorReason = @"Perl initialization failed; see the diagnostic output";

    int destructResult = [self cleanUp];
    // perl_destruct runs END blocks and returns the final exit status.
    if (*error == nil)
        result = destructResult;
    if (result != 0 || *error != nil) {
        if (perlErrorReason != nil)
            *error = [[NSError alloc] initWithDomain:@"dev.perla.run"
                code:result userInfo:@{ @"reason": perlErrorReason,
                                        NSLocalizedDescriptionKey: perlErrorReason }];
        else if (*error == nil) {
            NSString *reason = @"Perl failed; see the diagnostic output";
            *error = [[NSError alloc] initWithDomain:@"dev.perla.run"
                code:result userInfo:@{ @"reason": reason,
                                        NSLocalizedDescriptionKey: reason }];
        }
    }
    if (completion) completion(result);
}
}

- (BOOL) requestTermination {
    int result;

    @synchronized([PerlCtrl class]) {
        if (_PerlCtrlIdentity == NULL) {
            errno = ESRCH;
            return NO;
        }
        result = Perl_ios_interpreter_request_termination(
            Perl_ios_interpreter_pid(_PerlCtrlIdentity));
    }
    return result == 0;
}

-(int) cleanUp {
    int result = 0;
    @synchronized([PerlCtrl class]) {
        Perl_ios_interpreter_lock_creation();
        PERL_SET_CONTEXT(_PerlCtrlInterpreter);
        PL_perl_destruct_level = 1;
        result = destructPerlInterpreter(_PerlCtrlInterpreter);
        [[PerlCtrl getPerlInstanceDictionary] removeObjectForKey:[NSString stringWithFormat:@"%llx", (unsigned long long) _PerlCtrlInterpreter]];
        perl_free(_PerlCtrlInterpreter);
        if (Perl_ios_interpreter_current() == _PerlCtrlIdentity)
            Perl_ios_interpreter_set_current(_PerlCtrlPreviousIdentity);
        Perl_ios_interpreter_unregister(_PerlCtrlIdentity);
        _PerlCtrlIdentity = NULL;
        _PerlCtrlPreviousIdentity = NULL;
        // NSInteger rc = [self retainCount];
        NSArray *syms = [NSThread callStackSymbols];
        BOOL checkCBRunPerl = NO;
        for (NSString * sym in syms) {
             if ([sym rangeOfString:@"CBRunPerl"].location != NSNotFound) {
                 checkCBRunPerl = YES;
                 break;
             }
        }
        if (checkCBRunPerl) {
            [self dealloc];
        }
        //      TODO: PERL_SYS_TERM will kill the app, cannot be called at least on iOS
        Perl_ios_interpreter_unlock_creation();
    }
    return result;
}

- (id) initXS {

    [PerlCtrl initPerlInstanceDictionary: [NSMutableDictionary dictionaryWithCapacity:128]];

    if ((self = [super init])) {
        _PerlCtrlInterpreter = PERL_GET_CONTEXT;
        [PerlCtrl setPerlCtrl:self forPerlInterpreter:_PerlCtrlInterpreter];
        return [self retain];
    } else {
        // Wonder what happened here?
        return nil;
    }
}

@end
