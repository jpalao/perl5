#ifndef PERL_IOS_INTERPRETER_H
#define PERL_IOS_INTERPRETER_H

#include "../../perl.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#include <pthread.h>

typedef struct Perl_ios_interpreter Perl_ios_interpreter;
#ifndef PERL_IOS_IO_CONTEXT_TYPEDEF
#define PERL_IOS_IO_CONTEXT_TYPEDEF
typedef struct Perl_ios_io_context Perl_ios_io_context;
#endif

typedef enum {
    PERL_IOS_INTERPRETER_ROOT,
    PERL_IOS_INTERPRETER_RUNPERL,
    PERL_IOS_INTERPRETER_PSEUDOFORK
} Perl_ios_interpreter_kind;

Perl_ios_interpreter *
Perl_ios_interpreter_register(
    PerlInterpreter *interp,
    Perl_ios_interpreter *parent,
    Perl_ios_interpreter_kind kind);

void
Perl_ios_interpreter_retain(Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_release(Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_unregister(Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_set_thread(
    Perl_ios_interpreter *identity,
    pthread_t thread);

int
Perl_ios_interpreter_get_thread(
    Perl_ios_interpreter *identity,
    pthread_t *thread);

Perl_ios_interpreter *
Perl_ios_interpreter_current(void);

Perl_ios_interpreter_kind
Perl_ios_interpreter_get_kind(
    const Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_set_current(Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_clear_current(void);

Perl_ios_interpreter *
Perl_ios_interpreter_lookup_retain(Pid_t pid);

Pid_t
Perl_ios_interpreter_pid(const Perl_ios_interpreter *identity);

Pid_t
Perl_ios_interpreter_getpid(void);

Pid_t
Perl_ios_interpreter_native_pid(void);

Pid_t
Perl_ios_interpreter_native_ppid(void);

int
Perl_ios_interpreter_kill(pTHX_ Pid_t pid, int sig);

int
Perl_ios_interpreter_request_termination(Pid_t pid);

PerlInterpreter *
Perl_ios_interpreter_interp(const Perl_ios_interpreter *identity);

Perl_ios_interpreter *
Perl_ios_interpreter_parent(const Perl_ios_interpreter *identity);

int
Perl_ios_interpreter_set_io_context(
    Perl_ios_interpreter *identity,
    Perl_ios_io_context *context);

Perl_ios_io_context *
Perl_ios_interpreter_io_context(
    Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_lock_creation(void);

void
Perl_ios_interpreter_unlock_creation(void);

void
Perl_ios_interpreter_set_inherited_pid(Pid_t pid);

void
Perl_ios_interpreter_clear_inherited_pid(void);

void
Perl_ios_interpreter_set_inherited_parent_pid(Pid_t parent_pid);

void
Perl_ios_interpreter_clear_inherited_parent_pid(void);

Pid_t
Perl_ios_interpreter_getppid(void);

int
Perl_ios_interpreter_is_complete(Perl_ios_interpreter *identity);

void
Perl_ios_interpreter_complete(
    Perl_ios_interpreter *identity,
    int status);

int
Perl_ios_interpreter_status(
    Perl_ios_interpreter *identity);

int
Perl_ios_interpreter_consume_termination(void);

#endif

#endif
