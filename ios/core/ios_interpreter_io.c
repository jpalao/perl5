#include "EXTERN.h"
#include "perl.h"
#include "ios/core/ios_interpreter_io.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    int fd;
} Perl_ios_fd_endpoint;

static ssize_t
ios_fd_endpoint_read(
    void *opaque,
    unsigned char *bytes,
    size_t length)
{
    Perl_ios_fd_endpoint *endpoint = (Perl_ios_fd_endpoint *)opaque;

    return read(endpoint->fd, bytes, length);
}

static int
ios_fd_endpoint_write(
    void *opaque,
    const unsigned char *bytes,
    size_t length)
{
    Perl_ios_fd_endpoint *endpoint = (Perl_ios_fd_endpoint *)opaque;

    return (int)write(endpoint->fd, bytes, length);
}

static int
ios_fd_endpoint_close(void *opaque)
{
    Perl_ios_fd_endpoint *endpoint = (Perl_ios_fd_endpoint *)opaque;
    int result;

    if (endpoint->fd < 0)
        return 0;
    result = close(endpoint->fd);
    endpoint->fd = -1;
    return result;
}

static void
ios_fd_endpoint_destroy(void *opaque)
{
    Perl_ios_fd_endpoint *endpoint = (Perl_ios_fd_endpoint *)opaque;

    (void)ios_fd_endpoint_close(endpoint);
    free(endpoint);
}

struct Perl_ios_io_context {
    pthread_mutex_t mutex;
    unsigned int refcount;
    Perl_ios_io_endpoint stdin_endpoint;
    Perl_ios_io_endpoint stdout_endpoint;
    Perl_ios_io_endpoint stderr_endpoint;
};

static void
ios_io_endpoint_destroy(Perl_ios_io_endpoint *endpoint)
{
    if (endpoint->destroy != NULL)
        endpoint->destroy(endpoint->opaque);
    memset(endpoint, 0, sizeof(*endpoint));
}

static int
ios_io_context_set_endpoint(
    Perl_ios_io_context *context,
    Perl_ios_io_endpoint *destination,
    const Perl_ios_io_endpoint *endpoint)
{
    Perl_ios_io_endpoint replacement;

    if (context == NULL || destination == NULL || endpoint == NULL) {
        errno = EINVAL;
        return -1;
    }
    replacement = *endpoint;
    pthread_mutex_lock(&context->mutex);
    ios_io_endpoint_destroy(destination);
    *destination = replacement;
    pthread_mutex_unlock(&context->mutex);
    return 0;
}

static Perl_ios_io_endpoint *
ios_io_context_endpoint(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream)
{
    if (context == NULL)
        return NULL;
    switch (stream) {
    case PERL_IOS_IO_STDIN:
        return &context->stdin_endpoint;
    case PERL_IOS_IO_STDOUT:
        return &context->stdout_endpoint;
    case PERL_IOS_IO_STDERR:
        return &context->stderr_endpoint;
    default:
        errno = EINVAL;
        return NULL;
    }
}

Perl_ios_io_context *
Perl_ios_io_context_create(void)
{
    Perl_ios_io_context *context =
        (Perl_ios_io_context *)calloc(1, sizeof(*context));

    if (context == NULL) {
        errno = ENOMEM;
        return NULL;
    }
    if (pthread_mutex_init(&context->mutex, NULL) != 0) {
        free(context);
        errno = EAGAIN;
        return NULL;
    }
    context->refcount = 1;
    return context;
}

void
Perl_ios_io_context_retain(Perl_ios_io_context *context)
{
    if (context == NULL)
        return;
    pthread_mutex_lock(&context->mutex);
    context->refcount++;
    pthread_mutex_unlock(&context->mutex);
}

void
Perl_ios_io_context_release(Perl_ios_io_context *context)
{
    int destroy = 0;

    if (context == NULL)
        return;
    pthread_mutex_lock(&context->mutex);
    if (--context->refcount == 0)
        destroy = 1;
    pthread_mutex_unlock(&context->mutex);
    if (!destroy)
        return;

    ios_io_endpoint_destroy(&context->stdin_endpoint);
    ios_io_endpoint_destroy(&context->stdout_endpoint);
    ios_io_endpoint_destroy(&context->stderr_endpoint);
    pthread_mutex_destroy(&context->mutex);
    free(context);
}

int
Perl_ios_io_context_set_stdin(
    Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint)
{
    if (context == NULL) {
        errno = EINVAL;
        return -1;
    }
    return ios_io_context_set_endpoint(context, &context->stdin_endpoint,
        endpoint);
}

int
Perl_ios_io_context_set_stdout(
    Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint)
{
    if (context == NULL) {
        errno = EINVAL;
        return -1;
    }
    return ios_io_context_set_endpoint(context, &context->stdout_endpoint,
        endpoint);
}

int
Perl_ios_io_context_set_stderr(
    Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint)
{
    if (context == NULL) {
        errno = EINVAL;
        return -1;
    }
    return ios_io_context_set_endpoint(context, &context->stderr_endpoint,
        endpoint);
}

int
Perl_ios_io_context_set_fd(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream,
    int fd)
{
    Perl_ios_fd_endpoint *owner;
    Perl_ios_io_endpoint endpoint;
    int result;

    if (context == NULL || fd < 0) {
        errno = EINVAL;
        return -1;
    }
    owner = (Perl_ios_fd_endpoint *)calloc(1, sizeof(*owner));
    if (owner == NULL) {
        errno = ENOMEM;
        return -1;
    }
    owner->fd = fd;
    memset(&endpoint, 0, sizeof(endpoint));
    endpoint.opaque = owner;
    endpoint.read = ios_fd_endpoint_read;
    endpoint.write = ios_fd_endpoint_write;
    endpoint.close = ios_fd_endpoint_close;
    endpoint.destroy = ios_fd_endpoint_destroy;
    switch (stream) {
    case PERL_IOS_IO_STDIN:
        result = Perl_ios_io_context_set_stdin(context, &endpoint);
        break;
    case PERL_IOS_IO_STDOUT:
        result = Perl_ios_io_context_set_stdout(context, &endpoint);
        break;
    case PERL_IOS_IO_STDERR:
        result = Perl_ios_io_context_set_stderr(context, &endpoint);
        break;
    default:
        errno = EINVAL;
        result = -1;
        break;
    }
    if (result < 0)
        free(owner);
    return result;
}

ssize_t
Perl_ios_io_context_read(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream,
    void *bytes,
    size_t length)
{
    Perl_ios_io_endpoint *endpoint =
        ios_io_context_endpoint(context, stream);

    if (endpoint == NULL || (bytes == NULL && length != 0)) {
        errno = EINVAL;
        return -1;
    }
    if (endpoint->read == NULL) {
        errno = EPIPE;
        return -1;
    }
    return endpoint->read(endpoint->opaque,
        (unsigned char *)bytes, length);
}

int
Perl_ios_io_context_write(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream,
    const void *bytes,
    size_t length)
{
    Perl_ios_io_endpoint *endpoint =
        ios_io_context_endpoint(context, stream);

    if (endpoint == NULL || (bytes == NULL && length != 0)) {
        errno = EINVAL;
        return -1;
    }
    if (endpoint->write == NULL) {
        errno = EPIPE;
        return -1;
    }
    return endpoint->write(endpoint->opaque,
        (const unsigned char *)bytes, length);
}

int
Perl_ios_io_context_flush(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream)
{
    Perl_ios_io_endpoint *endpoint =
        ios_io_context_endpoint(context, stream);

    if (endpoint == NULL)
        return -1;
    if (endpoint->flush == NULL)
        return 0;
    return endpoint->flush(endpoint->opaque);
}

int
Perl_ios_io_context_close(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream)
{
    Perl_ios_io_endpoint *endpoint =
        ios_io_context_endpoint(context, stream);

    if (endpoint == NULL)
        return -1;
    if (endpoint->close == NULL)
        return 0;
    return endpoint->close(endpoint->opaque);
}

int
Perl_ios_io_context_has_endpoint(
    const Perl_ios_io_context *context,
    Perl_ios_io_stream stream)
{
    const Perl_ios_io_endpoint *endpoint;

    if (context == NULL) {
        errno = EINVAL;
        return -1;
    }
    switch (stream) {
    case PERL_IOS_IO_STDIN:
        endpoint = &context->stdin_endpoint;
        break;
    case PERL_IOS_IO_STDOUT:
        endpoint = &context->stdout_endpoint;
        break;
    case PERL_IOS_IO_STDERR:
        endpoint = &context->stderr_endpoint;
        break;
    default:
        errno = EINVAL;
        return -1;
    }
    return endpoint->read != NULL || endpoint->write != NULL
        || endpoint->flush != NULL
        || endpoint->close != NULL;
}

static const Perl_ios_io_endpoint *
ios_io_context_get_endpoint(
    const Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint)
{
    return context == NULL ? NULL : endpoint;
}

const Perl_ios_io_endpoint *
Perl_ios_io_context_stdin(const Perl_ios_io_context *context)
{
    return context == NULL
        ? NULL
        : ios_io_context_get_endpoint(context, &context->stdin_endpoint);
}

const Perl_ios_io_endpoint *
Perl_ios_io_context_stdout(const Perl_ios_io_context *context)
{
    return context == NULL
        ? NULL
        : ios_io_context_get_endpoint(context, &context->stdout_endpoint);
}

const Perl_ios_io_endpoint *
Perl_ios_io_context_stderr(const Perl_ios_io_context *context)
{
    return context == NULL
        ? NULL
        : ios_io_context_get_endpoint(context, &context->stderr_endpoint);
}

#endif
