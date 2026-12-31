#include "EXTERN.h"
#include "perl.h"
#include "ios/core/ios_interpreter.h"
#include "ios/core/ios_interpreter_io.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <unistd.h>

struct Perl_ios_interpreter {
    Perl_ios_interpreter *next;
    PerlInterpreter *interp;
    Perl_ios_interpreter *parent;
    Perl_ios_interpreter_kind kind;
    Perl_ios_io_context *io_context;
    Pid_t pid;
    pthread_t thread;
    int thread_set;
    int complete;
    int status;
    unsigned int refcount;
    volatile sig_atomic_t termination_requested;
    volatile sig_atomic_t termination_consumed;
};

static pthread_mutex_t ios_interpreter_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t ios_interpreter_creation_mutex = PTHREAD_MUTEX_INITIALIZER;
static Pid_t ios_interpreter_next_pid = 2;
static Perl_ios_interpreter *ios_interpreters;
static __thread Perl_ios_interpreter *ios_interpreter_current;
static __thread Pid_t ios_interpreter_inherited_pid;
static __thread int ios_interpreter_inherited_pid_set;
static __thread Pid_t ios_interpreter_inherited_parent_pid;
static __thread int ios_interpreter_inherited_parent_pid_set;

static void
ios_interpreter_unblock_signals(void)
{
    sigset_t set;

    sigemptyset(&set);
    sigaddset(&set, SIGHUP);
    sigaddset(&set, SIGINT);
    sigaddset(&set, SIGQUIT);
    sigaddset(&set, SIGABRT);
    sigaddset(&set, SIGALRM);
    sigaddset(&set, SIGCONT);
    sigaddset(&set, SIGTERM);
    sigaddset(&set, SIGTSTP);
    sigaddset(&set, SIGVTALRM);
    sigaddset(&set, SIGUSR1);
    sigaddset(&set, SIGUSR2);
    (void)pthread_sigmask(SIG_UNBLOCK, &set, NULL);
}

static Pid_t
ios_interpreter_allocate_pid_locked(void)
{
    Pid_t id = ios_interpreter_next_pid++;

    if (ios_interpreter_next_pid <= 1)
        ios_interpreter_next_pid = 2;
    if (id <= 1)
        id = ios_interpreter_next_pid++;
    return -id;
}

static void
ios_interpreter_retain_locked(Perl_ios_interpreter *identity)
{
    assert(identity->refcount > 0);
    identity->refcount++;
}

static void
ios_interpreter_free(Perl_ios_interpreter *identity)
{
    Perl_ios_interpreter *parent = identity->parent;

    Perl_ios_io_context_release(identity->io_context);
    free(identity);
    if (parent != NULL)
        Perl_ios_interpreter_release(parent);
}

Perl_ios_interpreter *
Perl_ios_interpreter_register(
    PerlInterpreter *interp,
    Perl_ios_interpreter *parent,
    Perl_ios_interpreter_kind kind)
{
    Perl_ios_interpreter *identity;

    if (interp == NULL) {
        errno = EINVAL;
        return NULL;
    }
    identity = (Perl_ios_interpreter *)calloc(1, sizeof(*identity));
    if (identity == NULL) {
        errno = ENOMEM;
        return NULL;
    }
    identity->interp = interp;
    identity->parent = parent;
    identity->kind = kind;
    identity->refcount = 1;

    pthread_mutex_lock(&ios_interpreter_mutex);
    identity->pid = ios_interpreter_allocate_pid_locked();
    if (parent != NULL)
        ios_interpreter_retain_locked(parent);
    identity->next = ios_interpreters;
    ios_interpreters = identity;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return identity;
}

void
Perl_ios_interpreter_retain(Perl_ios_interpreter *identity)
{
    if (identity == NULL)
        return;
    pthread_mutex_lock(&ios_interpreter_mutex);
    ios_interpreter_retain_locked(identity);
    pthread_mutex_unlock(&ios_interpreter_mutex);
}

void
Perl_ios_interpreter_release(Perl_ios_interpreter *identity)
{
    int free_identity = FALSE;

    if (identity == NULL)
        return;
    pthread_mutex_lock(&ios_interpreter_mutex);
    assert(identity->refcount > 0);
    if (--identity->refcount == 0)
        free_identity = TRUE;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    if (free_identity)
        ios_interpreter_free(identity);
}

void
Perl_ios_interpreter_unregister(Perl_ios_interpreter *identity)
{
    Perl_ios_interpreter **link;
    int release_registry = FALSE;

    if (identity == NULL)
        return;
    pthread_mutex_lock(&ios_interpreter_mutex);
    link = &ios_interpreters;
    while (*link != NULL && *link != identity)
        link = &(*link)->next;
    if (*link == identity) {
        *link = identity->next;
        release_registry = TRUE;
    }
    pthread_mutex_unlock(&ios_interpreter_mutex);
    if (release_registry)
        Perl_ios_interpreter_release(identity);
}

void
Perl_ios_interpreter_set_thread(
    Perl_ios_interpreter *identity,
    pthread_t thread)
{
    if (identity == NULL)
        return;
    pthread_mutex_lock(&ios_interpreter_mutex);
    identity->thread = thread;
    identity->thread_set = TRUE;
    pthread_mutex_unlock(&ios_interpreter_mutex);
}

int
Perl_ios_interpreter_get_thread(
    Perl_ios_interpreter *identity,
    pthread_t *thread)
{
    int result;

    if (identity == NULL)
        return FALSE;
    pthread_mutex_lock(&ios_interpreter_mutex);
    result = identity->thread_set;
    if (result && thread != NULL)
        *thread = identity->thread;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return result;
}

Perl_ios_interpreter *
Perl_ios_interpreter_current(void)
{
    return ios_interpreter_current;
}

Perl_ios_interpreter_kind
Perl_ios_interpreter_get_kind(
    const Perl_ios_interpreter *identity)
{
    return identity == NULL
        ? PERL_IOS_INTERPRETER_ROOT : identity->kind;
}

void
Perl_ios_interpreter_set_current(Perl_ios_interpreter *identity)
{
    ios_interpreter_current = identity;
    if (identity != NULL) {
        Perl_ios_interpreter_set_thread(identity, pthread_self());
        ios_interpreter_unblock_signals();
    }
}

void
Perl_ios_interpreter_clear_current(void)
{
    ios_interpreter_current = NULL;
}

Perl_ios_interpreter *
Perl_ios_interpreter_lookup_retain(Pid_t pid)
{
    Perl_ios_interpreter *identity;

    pthread_mutex_lock(&ios_interpreter_mutex);
    identity = ios_interpreters;
    while (identity != NULL && identity->pid != pid)
        identity = identity->next;
    if (identity != NULL)
        ios_interpreter_retain_locked(identity);
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return identity;
}

Pid_t
Perl_ios_interpreter_pid(const Perl_ios_interpreter *identity)
{
    return identity == NULL ? (Pid_t)0 : identity->pid;
}

Pid_t
Perl_ios_interpreter_getpid(void)
{
    Perl_ios_interpreter *identity = Perl_ios_interpreter_current();

    if (identity != NULL)
        return identity->pid;
    if (ios_interpreter_inherited_pid_set)
        return ios_interpreter_inherited_pid;
    return (Pid_t)getpid();
}

Pid_t
Perl_ios_interpreter_native_pid(void)
{
    return (Pid_t)getpid();
}

Pid_t
Perl_ios_interpreter_native_ppid(void)
{
    return (Pid_t)getppid();
}

int
Perl_ios_interpreter_kill(pTHX_ Pid_t pid, int sig)
{
    Perl_ios_interpreter *identity;
    Perl_ios_interpreter *current = Perl_ios_interpreter_current();
    pthread_t thread;
    int result;

    if (current != NULL && current->pid == pid) {
        if (sig == 0)
            return 0;
        Perl_csighandler3(sig, NULL, NULL);
        return 0;
    }

    identity = Perl_ios_interpreter_lookup_retain(pid);
    if (identity == NULL
        || Perl_ios_interpreter_is_complete(identity)
        || !Perl_ios_interpreter_get_thread(identity, &thread)) {
        Perl_ios_interpreter_release(identity);
        errno = ESRCH;
        return -1;
    }

    if (sig == 0)
        result = 0;
    else
        result = pthread_kill(thread, sig);
    Perl_ios_interpreter_release(identity);
    if (result != 0) {
        errno = result;
        return -1;
    }
    return 0;
}

int
Perl_ios_interpreter_request_termination(Pid_t pid)
{
    Perl_ios_interpreter *identity;
    pthread_t thread;
    int result;

    identity = Perl_ios_interpreter_lookup_retain(pid);
    if (identity == NULL) {
        errno = ESRCH;
        return -1;
    }

    pthread_mutex_lock(&ios_interpreter_mutex);
    if (identity->complete || !identity->thread_set) {
        pthread_mutex_unlock(&ios_interpreter_mutex);
        Perl_ios_interpreter_release(identity);
        errno = ESRCH;
        return -1;
    }
    thread = identity->thread;
    identity->termination_requested = TRUE;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    result = pthread_kill(thread, SIGCONT);
    Perl_ios_interpreter_release(identity);
    if (result != 0) {
        errno = result;
        return -1;
    }
    return 0;
}

PerlInterpreter *
Perl_ios_interpreter_interp(const Perl_ios_interpreter *identity)
{
    return identity == NULL ? NULL : identity->interp;
}

Perl_ios_interpreter *
Perl_ios_interpreter_parent(const Perl_ios_interpreter *identity)
{
    return identity == NULL ? NULL : identity->parent;
}

int
Perl_ios_interpreter_set_io_context(
    Perl_ios_interpreter *identity,
    Perl_ios_io_context *context)
{
    Perl_ios_io_context *previous;

    if (identity == NULL) {
        errno = EINVAL;
        return -1;
    }
    if (context != NULL)
        Perl_ios_io_context_retain(context);
    pthread_mutex_lock(&ios_interpreter_mutex);
    previous = identity->io_context;
    identity->io_context = context;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    Perl_ios_io_context_release(previous);
    return 0;
}

Perl_ios_io_context *
Perl_ios_interpreter_io_context(Perl_ios_interpreter *identity)
{
    Perl_ios_io_context *context;

    if (identity == NULL)
        return NULL;
    pthread_mutex_lock(&ios_interpreter_mutex);
    context = identity->io_context;
    if (context != NULL)
        Perl_ios_io_context_retain(context);
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return context;
}

void
Perl_ios_interpreter_lock_creation(void)
{
    pthread_mutex_lock(&ios_interpreter_creation_mutex);
}

void
Perl_ios_interpreter_unlock_creation(void)
{
    pthread_mutex_unlock(&ios_interpreter_creation_mutex);
}

void
Perl_ios_interpreter_set_inherited_pid(Pid_t pid)
{
    ios_interpreter_inherited_pid = pid;
    ios_interpreter_inherited_pid_set = TRUE;
}

void
Perl_ios_interpreter_clear_inherited_pid(void)
{
    ios_interpreter_inherited_pid = (Pid_t)0;
    ios_interpreter_inherited_pid_set = FALSE;
}

void
Perl_ios_interpreter_set_inherited_parent_pid(Pid_t parent_pid)
{
    ios_interpreter_inherited_parent_pid = parent_pid;
    ios_interpreter_inherited_parent_pid_set = TRUE;
}

void
Perl_ios_interpreter_clear_inherited_parent_pid(void)
{
    ios_interpreter_inherited_parent_pid = (Pid_t)0;
    ios_interpreter_inherited_parent_pid_set = FALSE;
}

Pid_t
Perl_ios_interpreter_getppid(void)
{
    Perl_ios_interpreter *identity = Perl_ios_interpreter_current();

    if (identity != NULL && identity->parent != NULL)
        return identity->parent->pid;
    if (ios_interpreter_inherited_parent_pid_set)
        return ios_interpreter_inherited_parent_pid;
    return (Pid_t)getppid();
}

int
Perl_ios_interpreter_is_complete(Perl_ios_interpreter *identity)
{
    int complete;

    if (identity == NULL)
        return FALSE;
    pthread_mutex_lock(&ios_interpreter_mutex);
    complete = identity->complete;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return complete;
}

void
Perl_ios_interpreter_complete(
    Perl_ios_interpreter *identity,
    int status)
{
    if (identity == NULL)
        return;
    pthread_mutex_lock(&ios_interpreter_mutex);
    identity->status = status;
    identity->complete = TRUE;
    pthread_mutex_unlock(&ios_interpreter_mutex);
}

int
Perl_ios_interpreter_status(
    Perl_ios_interpreter *identity)
{
    int status = 0;

    if (identity == NULL)
        return 0;
    pthread_mutex_lock(&ios_interpreter_mutex);
    status = identity->status;
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return status;
}

int
Perl_ios_interpreter_consume_termination(void)
{
    Perl_ios_interpreter *identity = Perl_ios_interpreter_current();
    int consume = FALSE;

    if (identity == NULL)
        return FALSE;
    pthread_mutex_lock(&ios_interpreter_mutex);
    if (identity->termination_requested && !identity->termination_consumed) {
        identity->termination_consumed = TRUE;
        consume = TRUE;
    }
    pthread_mutex_unlock(&ios_interpreter_mutex);
    return consume;
}

#endif
