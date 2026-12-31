#ifndef PERL_IOS_PSEUDOFORK_H
#define PERL_IOS_PSEUDOFORK_H

#include "../../perl.h"
#include "ios_interpreter.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#include <pthread.h>

typedef struct Perl_ios_pseudofork_child Perl_ios_pseudofork_child;
typedef int (*Perl_ios_pseudofork_child_startup)(pTHX_ void *);
typedef void (*Perl_ios_pseudofork_child_startup_cleanup)(void *);

void
Perl_ios_pseudofork_set_child_startup(
    Perl_ios_pseudofork_child_startup startup,
    void *arg,
    Perl_ios_pseudofork_child_startup_cleanup cleanup);

void
Perl_ios_pseudofork_set_child_stack_return(SSize_t offset);

void
Perl_ios_pseudofork_clear_child_stack_return(void);

Perl_ios_pseudofork_child *
Perl_ios_pseudofork_child_create(pTHX_ PerlInterpreter *parent,
                                  PerlInterpreter *interp,
                                  Perl_ios_interpreter *parent_identity);

void
Perl_ios_pseudofork_child_set_thread(
    Perl_ios_pseudofork_child *child, pthread_t thread);

void
Perl_ios_pseudofork_child_complete(
    Perl_ios_pseudofork_child *child, int status);

Pid_t
Perl_ios_pseudofork_child_pid(
    const Perl_ios_pseudofork_child *child);

PerlInterpreter *
Perl_ios_pseudofork_child_parent(
    const Perl_ios_pseudofork_child *child);

pthread_t
Perl_ios_pseudofork_child_thread(
    const Perl_ios_pseudofork_child *child);

int
Perl_ios_pseudofork_child_is_complete(
    const Perl_ios_pseudofork_child *child);

int
Perl_ios_pseudofork_child_status(
    const Perl_ios_pseudofork_child *child);

int
Perl_ios_pseudofork_child_join(
    Perl_ios_pseudofork_child *child);

void
Perl_ios_pseudofork_child_reap(
    pTHX_ Perl_ios_pseudofork_child *child);

Pid_t
Perl_ios_pseudofork_fork(pTHX);

Pid_t
Perl_ios_pseudofork_wait(pTHX_ Pid_t pid, int *statusp, int flags);

int
Perl_ios_pseudofork_set_current_pid(Pid_t pid);

void
Perl_ios_pseudofork_clear_current_pid(void);

void
Perl_ios_pseudofork_enqueue_parent_signal(int sig);

void
Perl_ios_pseudofork_dispatch_parent_events(pTHX);

void
Perl_ios_pseudofork_record_exit_status(I32 status);

int
Perl_ios_pseudofork_get_exit_status(I32 *statusp);

void
Perl_ios_pseudofork_join_all(pTHX_ PerlInterpreter *parent);

#endif /* PERL_IOS && USE_ITHREADS && HAS_PSEUDOFORK */

#endif /* PERL_IOS_PSEUDOFORK_H */
