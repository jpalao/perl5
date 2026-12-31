#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <TargetConditionals.h>
#import <ios/ios.h>
#import <fcntl.h>
#import <unistd.h>

static NSString *RunnerArgument(NSArray *arguments, NSString *name, NSString *fallback) {
    NSUInteger index = [arguments indexOfObject:name];
    if (index != NSNotFound && index + 1 < arguments.count) {
        return [arguments objectAtIndex:index + 1];
    }
    return fallback;
}

static NSString *RunnerTestDataDirectory(void) {
#if TARGET_OS_TV
    NSSearchPathDirectory directory = NSCachesDirectory;
#else
    NSSearchPathDirectory directory = NSDocumentDirectory;
#endif
    NSString *baseDirectory = [NSSearchPathForDirectoriesInDomains(directory,
                                                                    NSUserDomainMask,
                                                                    YES) firstObject];
    return [baseDirectory stringByAppendingPathComponent:@"perl-" PERL_VERSION_STRING "/build"];
}

static int RunPerlScript(NSString *scriptPath, NSString *outputPath, NSString *statusPath) {
    __block int normalizedResult = 255;
    @autoreleasepool {
        NSLog(@"Foundation runner starting Perl script: %@", scriptPath);
        setenv("PERL_FOUNDATION_RUNNER", "1", 1);
        __block NSError *error = nil;
        NSURL *scriptURL = [NSURL fileURLWithPath:scriptPath];
        NSString *workingDirectory = [[scriptURL URLByDeletingLastPathComponent] path];
        __block int perlResult = 255;
        BOOL scriptExists = [[NSFileManager defaultManager] fileExistsAtPath:scriptPath];
        NSLog(@"Foundation runner script exists: %@, working directory: %@",
            scriptExists ? @"YES" : @"NO", workingDirectory);
        if (!scriptExists) {
            NSError *statusError = nil;
            [@"1\n" writeToFile:statusPath
                    atomically:YES
                      encoding:NSUTF8StringEncoding
                         error:&statusError];
            if (statusError != nil) {
                NSLog(@"Could not write missing-script status: %@",
                    statusError.localizedDescription);
            }
            NSLog(@"Foundation runner cannot start missing Perl script: %@",
                scriptPath);
            return 1;
        }
        int stdoutPipeFD[2];
        int stderrPipeFD[2];
        if (pipe(stdoutPipeFD) < 0 || pipe(stderrPipeFD) < 0) {
            NSLog(@"Could not create output pipes: %s", strerror(errno));
            return 1;
        }
        int stdoutFD = stdoutPipeFD[1];
        int stderrFD = stderrPipeFD[1];
        NSFileHandle *stdoutReadHandle =
            [[NSFileHandle alloc] initWithFileDescriptor:stdoutPipeFD[0]
                                          closeOnDealloc:YES];
        NSFileHandle *stderrReadHandle =
            [[NSFileHandle alloc] initWithFileDescriptor:stderrPipeFD[0]
                                          closeOnDealloc:YES];
        NSMutableDictionary *perlDictionary = [[NSMutableDictionary alloc] initWithCapacity:128];
        [PerlCtrl initPerlInstanceDictionary:perlDictionary];
        dispatch_group_t pipeReaders = dispatch_group_create();
        dispatch_group_t mirrorWriters = dispatch_group_create();
        NSMutableString *capturedOutput = [[NSMutableString alloc] init];

        void (^drainPipe)(NSFileHandle *, int) = ^(NSFileHandle *readHandle, int outputDescriptor) {
            dispatch_group_enter(pipeReaders);
            int mirrorFD = dup(outputDescriptor);
            dispatch_queue_t mirrorQueue =
                dispatch_queue_create("dev.perla.iphone-runner.output",
                    DISPATCH_QUEUE_SERIAL);
            if (mirrorFD >= 0)
                dispatch_group_enter(mirrorWriters);
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
                @autoreleasepool {
                    while (YES) {
                        NSData *data = readHandle.availableData;
                        if (data.length == 0) {
                            break;
                        }
                        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
                        @synchronized (capturedOutput) {
                            [capturedOutput appendString:text];
                        }
                        if (mirrorFD >= 0) {
                            NSData *mirrorData = [data copy];
                            dispatch_async(mirrorQueue, ^{
                                const uint8_t *bytes = mirrorData.bytes;
                                size_t remaining = mirrorData.length;
                                while (remaining > 0) {
                                    ssize_t written = write(mirrorFD, bytes, remaining);
                                    if (written > 0) {
                                        bytes += written;
                                        remaining -= (size_t)written;
                                    } else if (written < 0 && errno == EINTR) {
                                        continue;
                                    } else {
                                        break;
                                    }
                                }
                            });
                        }
                    }
                    if (mirrorFD >= 0) {
                        dispatch_async(mirrorQueue, ^{
                            close(mirrorFD);
                            dispatch_group_leave(mirrorWriters);
                        });
                    }
                }
                dispatch_group_leave(pipeReaders);
            });
        };

        drainPipe(stdoutReadHandle, STDOUT_FILENO);
        drainPipe(stderrReadHandle, STDERR_FILENO);

        dispatch_sync(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            @autoreleasepool {
                PerlCtrl *controller = [[PerlCtrl alloc] init];
                [controller initWithFileName:scriptPath
                             withAbsolutePwd:workingDirectory
                                withDebugger:0
                                 withOptions:@[]
                               withArguments:nil
                withInputFD:-1
                                               withOutputFD:stdoutFD
                                withErrorFD:stderrFD
                                       error:&error
                                  completion:^(int result) {
                    perlResult = result;
                    NSLog(@"Foundation runner Perl completion result: %d", result);
                }];
            }
        });

        dispatch_group_wait(pipeReaders, DISPATCH_TIME_FOREVER);
        dispatch_group_wait(mirrorWriters,
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)));

        NSError *outputError = nil;
        [capturedOutput writeToFile:outputPath atomically:YES encoding:NSUTF8StringEncoding error:&outputError];
        if (capturedOutput.length > 0) {
            NSLog(@"Perl output captured");
        }
        if (outputError != nil) {
            NSLog(@"Could not write Perl output: %@", outputError.localizedDescription);
        }

        if (error != nil) {
            if (perlResult == 0) {
                perlResult = (int)error.code;
                if (perlResult == 0) {
                    perlResult = 255;
                }
            }
            NSString *reason = error.userInfo[@"reason"];
            NSString *message = reason ?: error.localizedDescription;
            NSLog(@"Perl error: %@", message);
        }

        NSLog(@"Foundation runner Perl invocation returned: %d", perlResult);

        NSString *status = [NSString stringWithFormat:@"%d\n", perlResult];
        NSError *statusError = nil;
        [status writeToFile:statusPath
                 atomically:YES
                   encoding:NSUTF8StringEncoding
                      error:&statusError];
        if (statusError != nil) {
            NSLog(@"Could not write status: %@", statusError.localizedDescription);
            perlResult = 255;
        }
        normalizedResult = perlResult == 0 ? 0 : 1;
    }
    return normalizedResult;
}

@interface FoundationRunnerDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, assign) BOOL testRunStarted;
@end

@implementation FoundationRunnerDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    NSString *testDataDirectory = RunnerTestDataDirectory();
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSError *directoryError = nil;
    if (![fileManager createDirectoryAtPath:testDataDirectory
                withIntermediateDirectories:YES
                                 attributes:nil
                                      error:&directoryError]) {
        NSLog(@"Foundation runner could not create test data directory %@: %@",
            testDataDirectory, directoryError);
    } else {
        NSString *markerPath = [testDataDirectory stringByAppendingPathComponent:@"iphone-runner.marker"];
        NSError *markerError = nil;
        if (![ @"didFinishLaunching\n" writeToFile:markerPath
                                       atomically:YES
                                         encoding:NSUTF8StringEncoding
                                            error:&markerError]) {
            NSLog(@"Foundation runner could not write launch marker %@: %@", markerPath, markerError);
        }
    }
    return YES;
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    if (self.testRunStarted) {
        return;
    }
    self.testRunStarted = YES;
    NSLog(@"Foundation runner became active");
    NSArray *arguments = [[NSProcessInfo processInfo] arguments];
    NSString *testDataDirectory = RunnerTestDataDirectory();
    NSString *fullTestScript = [testDataDirectory stringByAppendingPathComponent:@"t/ios_harness"];
    NSString *scriptPath = RunnerArgument(arguments, @"--script", fullTestScript);
    NSString *defaultOutput = [testDataDirectory stringByAppendingPathComponent:@"perl-tests.txt"];
    NSString *outputPath = RunnerArgument(arguments, @"--output", defaultOutput);
    NSString *defaultStatus = [testDataDirectory stringByAppendingPathComponent:@"perl-tests.status"];
    NSString *statusPath = RunnerArgument(arguments, @"--status", defaultStatus);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                    dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        int result = RunPerlScript(scriptPath, outputPath, statusPath);
        exit(result);
    });
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, (char **)argv, nil,
                                  NSStringFromClass([FoundationRunnerDelegate class]));
    }
}
