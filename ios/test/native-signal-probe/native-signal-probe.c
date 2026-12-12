#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

enum {
    MAIN_THREAD,
    WORKER_THREAD,
    CHILD_THREAD,
    THREAD_COUNT
};

enum {
    TURN_MAIN,
    TURN_WORKER,
    TURN_CHILD,
    TURN_DONE
};

struct signal_case {
    const char *label;
    volatile sig_atomic_t status;
    volatile sig_atomic_t result;
    volatile sig_atomic_t saved_errno;
    volatile sig_atomic_t handler_delta;
};

static volatile sig_atomic_t handler_counts[THREAD_COUNT];
static _Thread_local volatile sig_atomic_t *current_handler_count;
static pthread_mutex_t control_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t control_condition = PTHREAD_COND_INITIALIZER;
static pthread_t worker_thread;
static pthread_t child_thread;
static int ready_count;
static int turn;
static struct signal_case cases[] = {
    {"main->main", -1, 0, 0, 0},
    {"main->worker", -1, 0, 0, 0},
    {"main->child", -1, 0, 0, 0},
    {"worker->main", -1, 0, 0, 0},
    {"worker->worker", -1, 0, 0, 0},
    {"worker->child", -1, 0, 0, 0},
    {"child->main", -1, 0, 0, 0},
    {"child->worker", -1, 0, 0, 0},
    {"child->child", -1, 0, 0, 0}
};

static void
signal_handler(int signal_number)
{
    (void)signal_number;
    if (current_handler_count != NULL) {
        ++*current_handler_count;
    }
}

static int
wait_for_signal_count(volatile sig_atomic_t *count, sig_atomic_t expected)
{
    struct timespec delay = {0, 1000000};
    int attempts;

    for (attempts = 0; attempts < 1000; ++attempts) {
        if (*count >= expected) {
            return 0;
        }
        nanosleep(&delay, NULL);
    }
    return -1;
}

static void
wait_for_turn(int expected_turn)
{
    int condition_result;

    pthread_mutex_lock(&control_mutex);
    while (turn != expected_turn) {
        condition_result = pthread_cond_wait(&control_condition, &control_mutex);
        if (condition_result != 0) {
            fprintf(stderr, "probe=control operation=cond_wait error=%d (%s)\n",
                    condition_result, strerror(condition_result));
            break;
        }
    }
    pthread_mutex_unlock(&control_mutex);
}

static void
advance_turn(int next_turn)
{
    pthread_mutex_lock(&control_mutex);
    turn = next_turn;
    pthread_cond_broadcast(&control_condition);
    pthread_mutex_unlock(&control_mutex);
}

static void
run_signal_case(int case_index,
                pthread_t target,
                volatile sig_atomic_t *target_handler_count)
{
    struct signal_case *signal_case = &cases[case_index];
    sig_atomic_t initial_count = *target_handler_count;
    int wait_result;

    errno = 0;
    signal_case->result = pthread_kill(target, SIGUSR1);
    signal_case->saved_errno = errno;
    wait_result = wait_for_signal_count(target_handler_count, initial_count + 1);
    signal_case->handler_delta =
        (sig_atomic_t)(*target_handler_count - initial_count);
    signal_case->status =
        signal_case->result == 0 && wait_result == 0 ? 0 : -1;
}

static void *
child_main(void *argument)
{
    pthread_t main_thread = *(pthread_t *)argument;

    current_handler_count = &handler_counts[CHILD_THREAD];
    pthread_mutex_lock(&control_mutex);
    ++ready_count;
    pthread_cond_broadcast(&control_condition);
    pthread_mutex_unlock(&control_mutex);

    wait_for_turn(TURN_CHILD);
    run_signal_case(6, main_thread, &handler_counts[MAIN_THREAD]);
    run_signal_case(7, worker_thread, &handler_counts[WORKER_THREAD]);
    run_signal_case(8, pthread_self(), &handler_counts[CHILD_THREAD]);
    advance_turn(TURN_DONE);
    return NULL;
}

static void *
worker_main(void *argument)
{
    pthread_t main_thread = *(pthread_t *)argument;
    pthread_t child;
    int child_create_result;
    int child_join_result;

    current_handler_count = &handler_counts[WORKER_THREAD];
    child_create_result = pthread_create(&child, NULL, child_main, &main_thread);
    if (child_create_result != 0) {
        fprintf(stderr,
                "probe=worker operation=pthread_create error=%d (%s)\n",
                child_create_result, strerror(child_create_result));
        advance_turn(TURN_DONE);
        return NULL;
    }
    child_thread = child;

    pthread_mutex_lock(&control_mutex);
    ++ready_count;
    while (ready_count < 2) {
        pthread_cond_wait(&control_condition, &control_mutex);
    }
    turn = TURN_MAIN;
    pthread_cond_broadcast(&control_condition);
    pthread_mutex_unlock(&control_mutex);

    wait_for_turn(TURN_WORKER);
    run_signal_case(3, main_thread, &handler_counts[MAIN_THREAD]);
    run_signal_case(4, pthread_self(), &handler_counts[WORKER_THREAD]);
    run_signal_case(5, child, &handler_counts[CHILD_THREAD]);
    advance_turn(TURN_CHILD);

    wait_for_turn(TURN_DONE);
    child_join_result = pthread_join(child, NULL);
    if (child_join_result != 0) {
        fprintf(stderr, "probe=worker operation=pthread_join error=%d (%s)\n",
                child_join_result, strerror(child_join_result));
    }
    return NULL;
}

int
main(void)
{
    struct sigaction action;
    pthread_t main_thread = pthread_self();
    int worker_create_result;
    int worker_join_result;
    int case_index;
    int failed_cases = 0;

    current_handler_count = &handler_counts[MAIN_THREAD];
    memset(&action, 0, sizeof(action));
    action.sa_handler = signal_handler;
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGUSR1, &action, NULL) != 0) {
        fprintf(stderr, "probe=setup operation=sigaction errno=%d (%s)\n",
                errno, strerror(errno));
        return 2;
    }

    worker_create_result = pthread_create(&worker_thread, NULL, worker_main,
                                          &main_thread);
    if (worker_create_result != 0) {
        fprintf(stderr,
                "probe=worker operation=pthread_create error=%d (%s)\n",
                worker_create_result, strerror(worker_create_result));
        return 3;
    }

    pthread_mutex_lock(&control_mutex);
    while (ready_count < 2) {
        pthread_cond_wait(&control_condition, &control_mutex);
    }
    pthread_mutex_unlock(&control_mutex);

    wait_for_turn(TURN_MAIN);
    run_signal_case(0, main_thread, &handler_counts[MAIN_THREAD]);
    run_signal_case(1, worker_thread, &handler_counts[WORKER_THREAD]);
    run_signal_case(2, child_thread, &handler_counts[CHILD_THREAD]);
    advance_turn(TURN_WORKER);

    wait_for_turn(TURN_DONE);
    worker_join_result = pthread_join(worker_thread, NULL);
    if (worker_join_result != 0) {
        fprintf(stderr, "probe=main operation=pthread_join error=%d (%s)\n",
                worker_join_result, strerror(worker_join_result));
        return 4;
    }

    for (case_index = 0; case_index < (int)(sizeof(cases) / sizeof(cases[0]));
         ++case_index) {
        const struct signal_case *signal_case = &cases[case_index];

        printf("probe=%s result=%d errno=%d handler_delta=%d\n",
               signal_case->label,
               (int)signal_case->result,
               (int)signal_case->saved_errno,
               (int)signal_case->handler_delta);
        if (signal_case->status != 0 || signal_case->handler_delta != 1) {
            ++failed_cases;
        }
    }

    fflush(stdout);
    if (getenv("NATIVE_SIGNAL_PROBE_HOLD") != NULL) {
        sleep(5);
    }

    return failed_cases == 0 ? 0 : 5;
}
