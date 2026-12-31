#import <ios/PerlImports.h>
#import <ios/PerlCtrl.h>
#import <ios/NativeMethods.h>

#include "ios/core/ios_interpreter.h"

#ifdef GNUSTEP
#include <objc/objc.h>
#else
#if PERL_IOS
#import <objc/runtime.h>
#elif TARGET_OS_MAC
#import <objc/objc-runtime.h>
#endif
#endif

#import <XSUB.h>

#if !defined(PERL_IOS) || !defined(USE_ITHREADS) || !defined(HAS_PSEUDOFORK)
#error "The iOS XS bridge requires threads and pseudofork support"
#endif

extern void Perl_ios_set_system_callback(int (*callback)(void *, const char *, int, char **));

MODULE = ios	PACKAGE = ios

PROTOTYPES: ENABLE

IV
logical_pid()
    CODE:
        RETVAL = (IV)Perl_ios_interpreter_getpid();
        if (RETVAL >= 0)
            croak("Current Perl interpreter has no iOS logical identity");
    OUTPUT:
        RETVAL

IV
native_pid()
    CODE:
        RETVAL = (IV)Perl_ios_interpreter_native_pid();
    OUTPUT:
        RETVAL

IV
terminate(logical_pid)
    IV logical_pid
    CODE:
        RETVAL = Perl_ios_interpreter_request_termination(
            (Pid_t)logical_pid) == 0;
    OUTPUT:
        RETVAL

void
CBInit()
    CODE:
    NSAutoreleasePool *p = [[NSAutoreleasePool alloc] init];
    [[PerlCtrl alloc] initXS];
    Perl_ios_set_system_callback(CBRunPerlSystem);

void
CBCheckReadpipeTaint(command, check_environment)
    SV *command;
    bool check_environment;
    CODE:
        if (TAINTING_get) {
            ENTER;
            /* Restore the interpreter's taint state even if a check croaks. */
            SAVEBOOL(PL_tainted);
            TAINT_set(SvTAINTED(command));
            TAINT_PROPER("``");
            if (check_environment) {
                TAINT_ENV();
                taint_proper("Insecure %s%s", "EXEC");
            }
            LEAVE;
        }

void
CBTaintReadpipeResult(result)
    SV *result;
    CODE:
        SvTAINTED_on(result);

AV*
CBRunPerlCaptureStdout(json)
    const char* json;

SV*
CBRunPerl(json)
    const char* json;

SV*
CBYield(ti)
    double ti;
