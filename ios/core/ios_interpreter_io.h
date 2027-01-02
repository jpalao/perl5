#ifndef PERL_IOS_INTERPRETER_IO_H
#define PERL_IOS_INTERPRETER_IO_H

#include <stddef.h>
#include <sys/types.h>

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#ifndef PERL_IOS_IO_CONTEXT_TYPEDEF
#define PERL_IOS_IO_CONTEXT_TYPEDEF
typedef struct Perl_ios_io_context Perl_ios_io_context;
#endif

typedef enum {
    PERL_IOS_IO_STDIN,
    PERL_IOS_IO_STDOUT,
    PERL_IOS_IO_STDERR
} Perl_ios_io_stream;

typedef struct {
    ssize_t (*read)(void *opaque, unsigned char *bytes, size_t length);
    int (*write)(void *opaque, const unsigned char *bytes, size_t length);
    int (*flush)(void *opaque);
    int (*close)(void *opaque);
    void (*cancel)(void *opaque);
    void (*destroy)(void *opaque);
    void *opaque;
} Perl_ios_io_endpoint;

Perl_ios_io_context *
Perl_ios_io_context_create(void);

void
Perl_ios_io_context_retain(Perl_ios_io_context *context);

void
Perl_ios_io_context_release(Perl_ios_io_context *context);

int
Perl_ios_io_context_set_stdin(
    Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint);

int
Perl_ios_io_context_set_stdout(
    Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint);

int
Perl_ios_io_context_set_stderr(
    Perl_ios_io_context *context,
    const Perl_ios_io_endpoint *endpoint);

int
Perl_ios_io_context_set_fd(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream,
    int fd);
/*
 * Takes ownership of fd on success. The endpoint uses the descriptor's
 * blocking behavior, closes it on stream close or context destruction, and
 * reports a closed peer through the descriptor's normal EPIPE/EOF results.
 */

const Perl_ios_io_endpoint *
Perl_ios_io_context_stdin(
    const Perl_ios_io_context *context);

const Perl_ios_io_endpoint *
Perl_ios_io_context_stdout(
    const Perl_ios_io_context *context);

const Perl_ios_io_endpoint *
Perl_ios_io_context_stderr(
    const Perl_ios_io_context *context);

ssize_t
Perl_ios_io_context_read(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream,
    void *bytes,
    size_t length);

int
Perl_ios_io_context_write(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream,
    const void *bytes,
    size_t length);

int
Perl_ios_io_context_flush(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream);

int
Perl_ios_io_context_close(
    Perl_ios_io_context *context,
    Perl_ios_io_stream stream);

int
Perl_ios_io_context_has_endpoint(
    const Perl_ios_io_context *context,
    Perl_ios_io_stream stream);

#endif

#endif
