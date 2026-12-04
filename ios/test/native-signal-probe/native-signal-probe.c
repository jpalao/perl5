#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static volatile sig_atomic_t signal_count;
static volatile sig_atomic_t worker_received;
static volatile sig_atomic_t worker_ready;

static void
signal_handler(int signal_number)
{
    (void)signal_number;
    ++signal_count;
}

static void *
worker_main(void *argument)
{
    sig_atomic_t initial_count;
    struct timespec delay = {0, 1000000};

    (void)argument;
    worker_ready = 1;
    initial_count = signal_count;
    while (signal_count == initial_count) {
        nanosleep(&delay, NULL);
    }
    worker_received = 1;
    return NULL;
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

int
main(void)
{
    struct sigaction action;
    pthread_t worker;
    int create_result;
    int result;
    int saved_errno;
    int join_result;
    sig_atomic_t self_count;

    memset(&action, 0, sizeof(action));
    action.sa_handler = signal_handler;
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGUSR1, &action, NULL) != 0) {
        fprintf(stderr, "probe=setup operation=sigaction errno=%d (%s)\n",
                errno, strerror(errno));
        return 2;
    }

    self_count = signal_count;
    errno = 0;
    result = pthread_kill(pthread_self(), SIGUSR1);
    saved_errno = errno;
    if (result != 0 || wait_for_signal_count(self_count + 1) != 0) {
        fprintf(stderr,
                "probe=self result=%d errno=%d handler_delta=%d\n",
                result, saved_errno, (int)(signal_count - self_count));
        return 3;
    }
    printf("probe=self result=%d errno=%d handler_delta=%d\n",
           result, saved_errno, (int)(signal_count - self_count));

    create_result = pthread_create(&worker, NULL, worker_main, NULL);
    if (create_result != 0) {
        fprintf(stderr, "probe=worker operation=pthread_create errno=%d (%s)\n",
                create_result, strerror(create_result));
        return 4;
    }
    while (!worker_ready) {
        struct timespec delay = {0, 1000000};
        nanosleep(&delay, NULL);
    }

    self_count = signal_count;
    errno = 0;
    result = pthread_kill(worker, SIGUSR1);
    saved_errno = errno;
    if (result != 0 || wait_for_signal_count(self_count + 1) != 0) {
        fprintf(stderr,
                "probe=worker result=%d errno=%d handler_delta=%d\n",
                result, saved_errno, (int)(signal_count - self_count));
        pthread_cancel(worker);
        pthread_join(worker, NULL);
        return 5;
    }

    join_result = pthread_join(worker, NULL);
    if (join_result != 0) {
        fprintf(stderr, "probe=worker operation=pthread_join errno=%d (%s)\n",
                join_result, strerror(join_result));
        return 6;
    }
    printf("probe=worker result=%d errno=%d handler_delta=%d received=%d\n",
           result, saved_errno, (int)(signal_count - self_count),
           worker_received);
    return worker_received ? 0 : 7;
}
