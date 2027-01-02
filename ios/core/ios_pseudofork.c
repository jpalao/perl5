#include "EXTERN.h"
#include "perl.h"
#include "ios/core/ios_pseudofork.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

typedef struct {
    Perl_ios_pseudofork_child *child;
    PerlInterpreter *interp;
} Perl_ios_pseudofork_child_arg;

typedef struct Perl_ios_pseudofork_parent_queue
    Perl_ios_pseudofork_parent_queue;

struct Perl_ios_pseudofork_parent_queue {
    Perl_ios_pseudofork_parent_queue *next;
    PerlInterpreter *parent;
    volatile sig_atomic_t signal_pending;
};

struct Perl_ios_pseudofork_child {
    Perl_ios_pseudofork_child *next;
    Perl_ios_pseudofork_parent_queue *parent_queue;
    Perl_ios_interpreter *identity;
    PerlInterpreter *parent;
    pthread_t thread;
    int thread_set;
    int complete;
    int joining;
    int joined;
    int reaping;
    I32 exit_status;
    int exit_status_set;
    int status;
    unsigned int refcount;
    Perl_ios_pseudofork_child_startup startup;
    void *startup_arg;
    Perl_ios_pseudofork_child_startup_cleanup startup_cleanup;
    SSize_t child_stack_return;
};

static pthread_mutex_t ios_pseudofork_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ios_pseudofork_condition = PTHREAD_COND_INITIALIZER;
static Perl_ios_pseudofork_child *ios_pseudofork_children;
static Perl_ios_pseudofork_parent_queue *ios_pseudofork_parent_queues;
static __thread Perl_ios_pseudofork_child *ios_pseudofork_current_child;
static __thread Perl_ios_pseudofork_child_startup
    ios_pseudofork_pending_startup;
static __thread void *ios_pseudofork_pending_startup_arg;
static __thread Perl_ios_pseudofork_child_startup_cleanup
    ios_pseudofork_pending_startup_cleanup;
static __thread SSize_t ios_pseudofork_pending_stack_return = -1;

void
Perl_ios_pseudofork_set_child_startup(
    Perl_ios_pseudofork_child_startup startup,
    void *arg,
    Perl_ios_pseudofork_child_startup_cleanup cleanup)
{
    ios_pseudofork_pending_startup = startup;
    ios_pseudofork_pending_startup_arg = arg;
    ios_pseudofork_pending_startup_cleanup = cleanup;
}

void
Perl_ios_pseudofork_set_child_stack_return(SSize_t offset)
{
    ios_pseudofork_pending_stack_return = offset;
}

void
Perl_ios_pseudofork_clear_child_stack_return(void)
{
    ios_pseudofork_pending_stack_return = -1;
}

static void
ios_pseudofork_child_acquire_locked(
    Perl_ios_pseudofork_child *child)
{
    assert(child->refcount > 0);
    child->refcount++;
}

static void
ios_pseudofork_child_release(
    Perl_ios_pseudofork_child *child)
{
    int free_child = FALSE;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    assert(child->refcount > 0);
    if (--child->refcount == 0)
        free_child = TRUE;
    pthread_mutex_unlock(&ios_pseudofork_mutex);

    if (free_child)
        Safefree(child);
}

static int
ios_pseudofork_ignore_sigpipe(void)
{
    struct sigaction action;

    action.sa_handler = SIG_IGN;
    sigemptyset(&action.sa_mask);
    action.sa_flags = 0;
    return sigaction(SIGPIPE, &action, NULL);
}

static void
ios_pseudofork_remove_parent_queue_locked(
    Perl_ios_pseudofork_parent_queue *parent_queue)
{
    Perl_ios_pseudofork_child *child;
    Perl_ios_pseudofork_parent_queue **link;

    if (parent_queue->signal_pending)
        return;
    for (child = ios_pseudofork_children; child != NULL;
         child = child->next) {
        if (child->parent_queue == parent_queue)
            return;
    }
    link = &ios_pseudofork_parent_queues;
    while (*link != NULL && *link != parent_queue)
        link = &(*link)->next;
    if (*link == parent_queue) {
        *link = parent_queue->next;
        Safefree(parent_queue);
    }
}

static void
ios_pseudofork_wait_for_thread(
    Perl_ios_pseudofork_child *child)
{
    pthread_mutex_lock(&ios_pseudofork_mutex);
    while (!child->thread_set)
        (void)pthread_cond_wait(&ios_pseudofork_condition,
                                &ios_pseudofork_mutex);
    pthread_mutex_unlock(&ios_pseudofork_mutex);
}

static void *
ios_pseudofork_start_child(void *arg)
{
    Perl_ios_pseudofork_child_arg *child_arg =
        (Perl_ios_pseudofork_child_arg *)arg;
    Perl_ios_pseudofork_child *child = child_arg->child;
    PerlInterpreter *my_perl = child_arg->interp;
    int status = 0;
    I32 exit_status;
    int run_status;
    volatile int oldscope;
    int startup_status = 0;

    free(child_arg);
    ios_pseudofork_wait_for_thread(child);
    ios_pseudofork_current_child = child;
    PERL_SET_THX(my_perl);
    Perl_ios_interpreter_set_current(child->identity);
    if (child->startup != NULL) {
        startup_status = child->startup(aTHX_ child->startup_arg);
        if (child->startup_cleanup != NULL)
            child->startup_cleanup(child->startup_arg);
        child->startup = NULL;
        child->startup_arg = NULL;
        child->startup_cleanup = NULL;
    }
    if (child->child_stack_return >= 0)
        PL_stack_sp = PL_stack_base + child->child_stack_return;
    {
        dSP;
        dTARGET;
        EXTEND(SP, 1);
        PUSHi(0);
        PUTBACK;
    }

    oldscope = PL_scopestack_ix;
    if (startup_status == 0)
        PL_op = PL_op ? PL_op->op_next : NULL;

restart:
    {
        dJMPENV;

        JMPENV_PUSH(run_status);
        switch (run_status) {
        case 0:
            if (startup_status == 0) {
                CALLRUNOPS(aTHX);
                status = 0;
            }
            else
                status = 1 << 8;
            break;
        case 2:
            if (Perl_ios_pseudofork_get_exit_status(&exit_status))
                status = (exit_status & 0xff) << 8;
            else
                status = PL_statusvalue < 0
                    ? -1 : (PL_statusvalue & 0xff) << 8;
            while (PL_scopestack_ix > oldscope)
                LEAVE;
            FREETMPS;
            PL_curstash = PL_defstash;
            if (PL_endav && !PL_minus_c) {
                PERL_SET_PHASE(PERL_PHASE_END);
                call_list(oldscope, PL_endav);
            }
            break;
        case 3:
            if (PL_restartop) {
                POPSTACK_TO(PL_mainstack);
                PL_op = PL_restartop;
                PL_restartop = NULL;
                JMPENV_POP;
                goto restart;
            }
            status = 1 << 8;
            break;
        default:
            status = run_status << 8;
            break;
        }
        JMPENV_POP;
    }

    /*
     * The cloned interpreter inherits the parent's optree.  Do not let
     * perl_destruct() free that inherited tree as if it owned it.
     */
    PL_main_root = (OP *)NULL;

    Perl_ios_pseudofork_join_all(aTHX_ my_perl);
    perl_destruct(my_perl);
    perl_free(my_perl);
    Perl_ios_interpreter_clear_current();
    ios_pseudofork_current_child = NULL;
    Perl_ios_pseudofork_child_complete(child, status);
    ios_pseudofork_child_release(child);
    return NULL;
}

Perl_ios_pseudofork_child *
Perl_ios_pseudofork_child_create(pTHX_ PerlInterpreter *parent,
                                  PerlInterpreter *interp,
                                  Perl_ios_interpreter *parent_identity)
{
    Perl_ios_pseudofork_child *child;
    Perl_ios_pseudofork_parent_queue *parent_queue;

    Newxz(child, 1, Perl_ios_pseudofork_child);
    if (child == NULL)
        return NULL;
    child->identity = Perl_ios_interpreter_register(
        interp, parent_identity, PERL_IOS_INTERPRETER_PSEUDOFORK);
    if (child->identity == NULL) {
        Safefree(child);
        return NULL;
    }
    child->parent = parent;
    child->refcount = 1;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    parent_queue = ios_pseudofork_parent_queues;
    while (parent_queue != NULL && parent_queue->parent != parent)
        parent_queue = parent_queue->next;
    if (parent_queue == NULL) {
        Newxz(parent_queue, 1, Perl_ios_pseudofork_parent_queue);
        if (parent_queue == NULL) {
            pthread_mutex_unlock(&ios_pseudofork_mutex);
            Perl_ios_interpreter_unregister(child->identity);
            Safefree(child);
            return NULL;
        }
        parent_queue->parent = parent;
        parent_queue->next = ios_pseudofork_parent_queues;
        ios_pseudofork_parent_queues = parent_queue;
    }
    child->parent_queue = parent_queue;
    child->next = ios_pseudofork_children;
    ios_pseudofork_children = child;
    pthread_mutex_unlock(&ios_pseudofork_mutex);

    return child;
}

void
Perl_ios_pseudofork_child_set_thread(
    Perl_ios_pseudofork_child *child, pthread_t thread)
{
    pthread_mutex_lock(&ios_pseudofork_mutex);
    child->thread = thread;
    child->thread_set = TRUE;
    pthread_cond_broadcast(&ios_pseudofork_condition);
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    Perl_ios_interpreter_set_thread(child->identity, thread);
}

void
Perl_ios_pseudofork_child_complete(
    Perl_ios_pseudofork_child *child, int status)
{
    pthread_mutex_lock(&ios_pseudofork_mutex);
    child->status = status;
    child->complete = TRUE;
    pthread_cond_broadcast(&ios_pseudofork_condition);
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    Perl_ios_interpreter_complete(child->identity, status);
}

Pid_t
Perl_ios_pseudofork_child_pid(
    const Perl_ios_pseudofork_child *child)
{
    return Perl_ios_interpreter_pid(child->identity);
}

PerlInterpreter *
Perl_ios_pseudofork_child_parent(
    const Perl_ios_pseudofork_child *child)
{
    return child->parent;
}

pthread_t
Perl_ios_pseudofork_child_thread(
    const Perl_ios_pseudofork_child *child)
{
    return child->thread;
}

int
Perl_ios_pseudofork_child_is_complete(
    const Perl_ios_pseudofork_child *child)
{
    int complete;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    complete = child->complete;
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    return complete;
}

int
Perl_ios_pseudofork_child_status(
    const Perl_ios_pseudofork_child *child)
{
    int status;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    status = child->status;
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    return status;
}

static Perl_ios_pseudofork_child *
ios_pseudofork_find_child_locked(PerlInterpreter *parent,
                                  Pid_t pid)
{
    Perl_ios_pseudofork_child *child = ios_pseudofork_children;

    while (child != NULL) {
        if (child->parent == parent
            && (pid == -1
                || Perl_ios_interpreter_pid(child->identity) == pid))
            return child;
        child = child->next;
    }
    return NULL;
}

static Perl_ios_pseudofork_child *
ios_pseudofork_find_completed_child_locked(PerlInterpreter *parent,
                                           Pid_t pid)
{
    Perl_ios_pseudofork_child *child = ios_pseudofork_children;

    while (child != NULL) {
        if (child->parent == parent
            && (pid == -1
                || Perl_ios_interpreter_pid(child->identity) == pid)
            && child->complete && !child->reaping)
            return child;
        child = child->next;
    }
    return NULL;
}

Pid_t
Perl_ios_pseudofork_wait(pTHX_ Pid_t pid, int *statusp, int flags)
{
    Perl_ios_pseudofork_child *child;
    Pid_t child_pid;
    int result;
    int status;

    if (pid >= 0) {
        errno = ECHILD;
        return -1;
    }

    pthread_mutex_lock(&ios_pseudofork_mutex);
    if (ios_pseudofork_find_child_locked(aTHX_ pid) == NULL) {
        pthread_mutex_unlock(&ios_pseudofork_mutex);
        errno = ECHILD;
        return -1;
    }
    for (;;) {
        child = ios_pseudofork_find_completed_child_locked(aTHX_ pid);
        if (child != NULL)
            break;
        if (ios_pseudofork_find_child_locked(aTHX_ pid) == NULL) {
            pthread_mutex_unlock(&ios_pseudofork_mutex);
            errno = ECHILD;
            return -1;
        }
        if (flags & WNOHANG) {
            pthread_mutex_unlock(&ios_pseudofork_mutex);
            return 0;
        }
        result = pthread_cond_wait(&ios_pseudofork_condition,
                                   &ios_pseudofork_mutex);
        if (result != 0) {
            pthread_mutex_unlock(&ios_pseudofork_mutex);
            errno = result;
            return -1;
        }
    }
    child->reaping = TRUE;
    ios_pseudofork_child_acquire_locked(child);
    status = child->status;
    pthread_mutex_unlock(&ios_pseudofork_mutex);

    if (Perl_ios_pseudofork_child_join(child) == -1) {
        pthread_mutex_lock(&ios_pseudofork_mutex);
        child->reaping = FALSE;
        pthread_cond_broadcast(&ios_pseudofork_condition);
        pthread_mutex_unlock(&ios_pseudofork_mutex);
        ios_pseudofork_child_release(child);
        return -1;
    }
    if (statusp != NULL)
        *statusp = status;
    child_pid = Perl_ios_interpreter_pid(child->identity);
    Perl_ios_pseudofork_child_reap(aTHX_ child);
    ios_pseudofork_child_release(child);
    return child_pid;
}

Pid_t
Perl_ios_pseudofork_fork(pTHX)
{
    PerlInterpreter *parent = aTHX;
    Perl_ios_pseudofork_child *child;
    Perl_ios_pseudofork_child_arg *child_arg;
    PerlInterpreter *interp;
    pthread_t thread;
    int result;
    Perl_ios_pseudofork_child_startup startup =
        ios_pseudofork_pending_startup;
    void *startup_arg = ios_pseudofork_pending_startup_arg;
    Perl_ios_pseudofork_child_startup_cleanup startup_cleanup =
        ios_pseudofork_pending_startup_cleanup;
    SSize_t child_stack_return = ios_pseudofork_pending_stack_return;

    ios_pseudofork_pending_startup = NULL;
    ios_pseudofork_pending_startup_arg = NULL;
    ios_pseudofork_pending_startup_cleanup = NULL;
    ios_pseudofork_pending_stack_return = -1;

    /*
     * Pseudofork children share the native process, so SIGPIPE cannot be
     * isolated to one child. Convert broken-pipe writes into EPIPE instead
     * of allowing one interpreter to terminate the entire runner.
     */
    if (ios_pseudofork_ignore_sigpipe() == -1)
    {
        if (startup_cleanup != NULL)
            startup_cleanup(startup_arg);
        return -1;
    }

    interp = perl_clone(parent, CLONEf_COPY_STACKS | CLONEf_CLONE_HOST);
    if (interp == NULL) {
        if (startup_cleanup != NULL)
            startup_cleanup(startup_arg);
        errno = ENOMEM;
        return -1;
    }
    PERL_SET_THX(parent);

    child = Perl_ios_pseudofork_child_create(
        aTHX_ parent, interp, Perl_ios_interpreter_current());
    child_arg = (Perl_ios_pseudofork_child_arg *)
        malloc(sizeof(*child_arg));
    if (child == NULL || child_arg == NULL) {
        if (child_arg != NULL)
            free(child_arg);
        if (startup_cleanup != NULL)
            startup_cleanup(startup_arg);
        if (child != NULL)
            Perl_ios_pseudofork_child_reap(aTHX_ child);
        perl_destruct(interp);
        perl_free(interp);
        errno = ENOMEM;
        return -1;
    }
    child_arg->child = child;
    child_arg->interp = interp;
    child->startup = startup;
    child->startup_arg = startup_arg;
    child->startup_cleanup = startup_cleanup;
    child->child_stack_return = child_stack_return;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    ios_pseudofork_child_acquire_locked(child);
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    result = pthread_create(&thread, NULL, ios_pseudofork_start_child,
                            child_arg);
    if (result != 0) {
        if (startup_cleanup != NULL)
            startup_cleanup(startup_arg);
        free(child_arg);
        ios_pseudofork_child_release(child);
        Perl_ios_pseudofork_child_reap(aTHX_ child);
        perl_destruct(interp);
        perl_free(interp);
        errno = result;
        return -1;
    }
    Perl_ios_pseudofork_child_set_thread(child, thread);
    return Perl_ios_pseudofork_child_pid(child);
}

int
Perl_ios_pseudofork_child_join(
    Perl_ios_pseudofork_child *child)
{
    pthread_t thread;
    int result;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    while (child->joining && !child->joined)
        pthread_cond_wait(&ios_pseudofork_condition, &ios_pseudofork_mutex);
    if (!child->thread_set || child->joined) {
        pthread_mutex_unlock(&ios_pseudofork_mutex);
        return 0;
    }
    thread = child->thread;
    if (pthread_equal(pthread_self(), thread)) {
        pthread_mutex_unlock(&ios_pseudofork_mutex);
        errno = EDEADLK;
        return -1;
    }
    child->joining = TRUE;
    pthread_mutex_unlock(&ios_pseudofork_mutex);

    result = pthread_join(thread, NULL);
    if (result != 0) {
        pthread_mutex_lock(&ios_pseudofork_mutex);
        child->joining = FALSE;
        pthread_cond_broadcast(&ios_pseudofork_condition);
        pthread_mutex_unlock(&ios_pseudofork_mutex);
        errno = result;
        return -1;
    }
    pthread_mutex_lock(&ios_pseudofork_mutex);
    child->joining = FALSE;
    child->joined = TRUE;
    pthread_cond_broadcast(&ios_pseudofork_condition);
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    return 0;
}

void
Perl_ios_pseudofork_child_reap(
    pTHX_ Perl_ios_pseudofork_child *child)
{
    Perl_ios_pseudofork_child **link;
    Perl_ios_pseudofork_parent_queue *parent_queue;

    pthread_mutex_lock(&ios_pseudofork_mutex);
    parent_queue = child->parent_queue;
    link = &ios_pseudofork_children;
    while (*link != NULL && *link != child)
        link = &(*link)->next;
    if (*link == child)
        *link = child->next;
    ios_pseudofork_remove_parent_queue_locked(parent_queue);
    pthread_mutex_unlock(&ios_pseudofork_mutex);

    Perl_ios_interpreter_unregister(child->identity);
    ios_pseudofork_child_release(child);
}

int
Perl_ios_pseudofork_set_current_pid(Pid_t pid)
{
    Perl_ios_interpreter *identity =
        Perl_ios_interpreter_lookup_retain(pid);

    if (identity == NULL) {
        errno = ESRCH;
        return -1;
    }
    Perl_ios_interpreter_set_current(identity);
    Perl_ios_interpreter_release(identity);
    return 0;
}

void
Perl_ios_pseudofork_clear_current_pid(void)
{
    Perl_ios_interpreter_clear_current();
}

void
Perl_ios_pseudofork_enqueue_parent_signal(int sig)
{
    if (sig == SIGUSR1 && ios_pseudofork_current_child != NULL
        && ios_pseudofork_current_child->parent_queue != NULL)
        ios_pseudofork_current_child->parent_queue->signal_pending = TRUE;
}

void
Perl_ios_pseudofork_dispatch_parent_events(pTHX)
{
    Perl_ios_pseudofork_parent_queue *parent_queue;

    for (;;) {
        pthread_mutex_lock(&ios_pseudofork_mutex);
        parent_queue = ios_pseudofork_parent_queues;
        while (parent_queue != NULL
               && (parent_queue->parent != aTHX
                   || !parent_queue->signal_pending))
            parent_queue = parent_queue->next;
        if (parent_queue != NULL)
            parent_queue->signal_pending = FALSE;
        if (parent_queue != NULL)
            ios_pseudofork_remove_parent_queue_locked(parent_queue);
        pthread_mutex_unlock(&ios_pseudofork_mutex);

        if (parent_queue == NULL)
            return;
        Perl_csighandler3(SIGUSR1, NULL, NULL);
    }
}

void
Perl_ios_pseudofork_record_exit_status(I32 status)
{
    Perl_ios_pseudofork_child *child;
    Pid_t pid;

    child = ios_pseudofork_current_child;
    pid = Perl_ios_interpreter_getpid();
    pthread_mutex_lock(&ios_pseudofork_mutex);
    if (child == NULL) {
        child = ios_pseudofork_children;
        while (child != NULL
               && Perl_ios_interpreter_pid(child->identity) != pid)
            child = child->next;
    }
    if (child != NULL) {
        child->exit_status = status;
        child->exit_status_set = TRUE;
    }
    pthread_mutex_unlock(&ios_pseudofork_mutex);
}

int
Perl_ios_pseudofork_get_exit_status(I32 *statusp)
{
    Perl_ios_pseudofork_child *child;
    int result;
    Pid_t pid;

    child = ios_pseudofork_current_child;
    pid = Perl_ios_interpreter_getpid();
    pthread_mutex_lock(&ios_pseudofork_mutex);
    if (child == NULL) {
        child = ios_pseudofork_children;
        while (child != NULL
               && Perl_ios_interpreter_pid(child->identity) != pid)
            child = child->next;
    }
    result = child != NULL && child->exit_status_set;
    if (result && statusp != NULL)
        *statusp = child->exit_status;
    pthread_mutex_unlock(&ios_pseudofork_mutex);
    if (result) {
        return TRUE;
    }
    return FALSE;
}

void
Perl_ios_pseudofork_join_all(pTHX_ PerlInterpreter *parent)
{
    Perl_ios_pseudofork_child *child;

    for (;;) {
        pthread_mutex_lock(&ios_pseudofork_mutex);
        child = ios_pseudofork_children;
        while (child != NULL
               && (child->parent != parent || child->reaping))
            child = child->next;
        if (child != NULL) {
            child->reaping = TRUE;
            ios_pseudofork_child_acquire_locked(child);
        }
        pthread_mutex_unlock(&ios_pseudofork_mutex);

        if (child == NULL)
            return;
        if (Perl_ios_pseudofork_child_join(child) == -1) {
            pthread_mutex_lock(&ios_pseudofork_mutex);
            child->reaping = FALSE;
            pthread_cond_broadcast(&ios_pseudofork_condition);
            pthread_mutex_unlock(&ios_pseudofork_mutex);
            ios_pseudofork_child_release(child);
            return;
        }
        Perl_ios_pseudofork_child_reap(aTHX_ child);
        ios_pseudofork_child_release(child);
    }
}

#endif /* PERL_IOS && USE_ITHREADS && HAS_PSEUDOFORK */
