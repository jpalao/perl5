#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static volatile sig_atomic_t signal_count;
static volatile sig_atomic_t worker_status = -1;
static volatile sig_atomic_t worker_result;
static volatile sig_atomic_t worker_errno;
static volatile sig_atomic_t worker_handler_delta;
static volatile sig_atomic_t child_status = -1;
static volatile sig_atomic_t child_result;
static volatile sig_atomic_t child_errno;
static volatile sig_atomic_t child_handler_delta;

static void
signal_handler(int signal_number)
{
    (void)signal_number;
    ++signal_count;
}

static int
wait_for_signal_count(sig_atomic_t expected)
{
    struct timespec delay = {0, 1000000};
    int attempts;

    for (attempts = 0; attempts < 1000; ++attempts) {
        if (signal_count >= expected) {
            return 0;
        }
        nanosleep(&delay, NULL);
    }
    return -1;
}

static int
self_signal(volatile sig_atomic_t *result,
            volatile sig_atomic_t *saved_errno,
            volatile sig_atomic_t *handler_delta)
{
    sig_atomic_t initial_count = signal_count;
    int wait_result;

    errno = 0;
    *result = pthread_kill(pthread_self(), SIGUSR1);
    *saved_errno = errno;
    wait_result = wait_for_signal_count(initial_count + 1);
    *handler_delta = (int)(signal_count - initial_count);
    return *result == 0 && wait_result == 0 ? 0 : -1;
}

static void *
child_main(void *argument)
{
    (void)argument;
    child_status = self_signal(&child_result, &child_errno,
                               &child_handler_delta);
    return NULL;
}

static void *
worker_main(void *argument)
{
    pthread_t child;
    int child_create_result;
    int child_join_result;

    (void)argument;
    worker_status = self_signal(&worker_result, &worker_errno,
                                &worker_handler_delta);
    if (worker_status != 0) {
        child_status = -1;
        return NULL;
    }

    child_create_result = pthread_create(&child, NULL, child_main, NULL);
    if (child_create_result != 0) {
        child_status = -1;
        child_result = child_create_result;
        child_errno = child_create_result;
        return NULL;
    }

    child_join_result = pthread_join(child, NULL);
    if (child_join_result != 0) {
        child_status = -1;
        child_result = child_join_result;
        child_errno = child_join_result;
    }
    return NULL;
}

int
main(void)
{
    struct sigaction action;
    pthread_t worker;
    sig_atomic_t main_result;
    sig_atomic_t main_errno;
    sig_atomic_t main_handler_delta;
    int worker_create_result;
    int worker_join_result;

    memset(&action, 0, sizeof(action));
    action.sa_handler = signal_handler;
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGUSR1, &action, NULL) != 0) {
        fprintf(stderr, "probe=setup operation=sigaction errno=%d (%s)\n",
                errno, strerror(errno));
        return 2;
    }

    if (self_signal(&main_result, &main_errno, &main_handler_delta) != 0) {
        fprintf(stderr, "probe=main-self result=%d errno=%d handler_delta=%d\n",
                main_result, main_errno, main_handler_delta);
        return 3;
    }
    printf("probe=main-self result=%d errno=%d handler_delta=%d\n",
           main_result, main_errno, main_handler_delta);

    worker_create_result = pthread_create(&worker, NULL, worker_main, NULL);
    if (worker_create_result != 0) {
        fprintf(stderr,
                "probe=worker-self operation=pthread_create errno=%d (%s)\n",
                worker_create_result, strerror(worker_create_result));
        return 4;
    }

    worker_join_result = pthread_join(worker, NULL);
    if (worker_join_result != 0) {
        fprintf(stderr,
                "probe=worker-self operation=pthread_join errno=%d (%s)\n",
                worker_join_result, strerror(worker_join_result));
        return 5;
    }

    printf("probe=worker-self result=%d errno=%d handler_delta=%d\n",
           (int)worker_result, (int)worker_errno,
           (int)worker_handler_delta);
    printf("probe=child-self result=%d errno=%d handler_delta=%d\n",
           (int)child_result, (int)child_errno,
           (int)child_handler_delta);

    return worker_status == 0 && child_status == 0
        && worker_handler_delta == 1 && child_handler_delta == 1 ? 0 : 6;
}
