#include "EXTERN.h"
#include "perl.h"
#include "perliol.h"
#include "ios/core/ios_interpreter.h"
#include "ios/core/ios_interpreter_io.h"
#include "ios/core/ios_perlio.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

#include <errno.h>

typedef struct {
    PerlIOl base;
    Perl_ios_io_context *context;
    Perl_ios_io_stream stream;
    int closed;
} Perl_ios_endpoint_layer;

static IV
ios_perlio_pushed(pTHX_ PerlIO *f, const char *mode, SV *arg,
    PerlIO_funcs *tab)
{
    Perl_ios_endpoint_layer *layer = PerlIOSelf(f, Perl_ios_endpoint_layer);

    PERL_UNUSED_ARG(mode);
    PERL_UNUSED_ARG(arg);
    PERL_UNUSED_ARG(tab);
    layer->stream = f == PerlIO_stdin()
        ? PERL_IOS_IO_STDIN
        : f == PerlIO_stdout()
            ? PERL_IOS_IO_STDOUT
            : PERL_IOS_IO_STDERR;
    layer->closed = 0;
    PerlIOBase(f)->flags |= PERLIO_F_OPEN;
    if (layer->stream == PERL_IOS_IO_STDIN)
        PerlIOBase(f)->flags |= PERLIO_F_CANREAD;
    else
        PerlIOBase(f)->flags |= PERLIO_F_CANWRITE;
    return 0;
}

static IV
ios_perlio_popped(pTHX_ PerlIO *f)
{
    Perl_ios_endpoint_layer *layer = PerlIOSelf(f, Perl_ios_endpoint_layer);

    if (!layer->closed) {
        (void)Perl_ios_io_context_close(layer->context, layer->stream);
        layer->closed = 1;
    }
    Perl_ios_io_context_release(layer->context);
    layer->context = NULL;
    return 0;
}

static SSize_t
ios_perlio_read(pTHX_ PerlIO *f, void *buffer, Size_t length)
{
    Perl_ios_endpoint_layer *layer = PerlIOSelf(f, Perl_ios_endpoint_layer);
    ssize_t result;

    if (layer->context == NULL
        || !Perl_ios_io_context_has_endpoint(layer->context, layer->stream))
        return PerlIO_read(PerlIONext(f), buffer, length);
    result = Perl_ios_io_context_read(layer->context, layer->stream,
        buffer, length);
    if (result < 0) {
        PerlIOBase(f)->err = errno;
        PerlIOBase(f)->flags |= PERLIO_F_ERROR;
    } else if (result == 0 && length != 0) {
        PerlIOBase(f)->flags |= PERLIO_F_EOF;
    }
    return result;
}

static SSize_t
ios_perlio_write(pTHX_ PerlIO *f, const void *buffer, Size_t length)
{
    Perl_ios_endpoint_layer *layer = PerlIOSelf(f, Perl_ios_endpoint_layer);
    int result;

    if (layer->context == NULL
        || !Perl_ios_io_context_has_endpoint(layer->context, layer->stream))
        return PerlIO_write(PerlIONext(f), buffer, length);
    result = Perl_ios_io_context_write(layer->context, layer->stream,
        buffer, length);
    if (result < 0 || (Size_t)result > length) {
        PerlIOBase(f)->err = result < 0 ? errno : EIO;
        PerlIOBase(f)->flags |= PERLIO_F_ERROR;
        return -1;
    }
    return result;
}

static IV
ios_perlio_flush(pTHX_ PerlIO *f)
{
    Perl_ios_endpoint_layer *layer = PerlIOSelf(f, Perl_ios_endpoint_layer);
    int result;

    if (layer->context == NULL
        || !Perl_ios_io_context_has_endpoint(layer->context, layer->stream))
        return PerlIO_flush(PerlIONext(f));
    result = Perl_ios_io_context_flush(layer->context, layer->stream);
    if (result < 0) {
        PerlIOBase(f)->err = errno;
        PerlIOBase(f)->flags |= PERLIO_F_ERROR;
    }
    return result;
}

static IV
ios_perlio_close(pTHX_ PerlIO *f)
{
    Perl_ios_endpoint_layer *layer = PerlIOSelf(f, Perl_ios_endpoint_layer);
    int result = 0;

    if (layer->context != NULL && !layer->closed
        && Perl_ios_io_context_has_endpoint(layer->context, layer->stream)) {
        result = Perl_ios_io_context_close(layer->context, layer->stream);
        layer->closed = 1;
    }
    if (result < 0) {
        PerlIOBase(f)->err = errno;
        PerlIOBase(f)->flags |= PERLIO_F_ERROR;
    }
    {
        int lower_result = PerlIOBase_close(aTHX_ f);
        if (result == 0)
            result = lower_result;
    }
    return result;
}

static IV
ios_perlio_seek_fail(pTHX_ PerlIO *f, Off_t offset, int whence)
{
    PERL_UNUSED_ARG(f);
    PERL_UNUSED_ARG(offset);
    PERL_UNUSED_ARG(whence);
    return -1;
}

static Off_t
ios_perlio_tell_fail(pTHX_ PerlIO *f)
{
    PERL_UNUSED_ARG(f);
    return -1;
}

static PerlIO_funcs ios_perlio_endpoint = {
    .fsize = sizeof(PerlIO_funcs),
    .name = "ios_endpoint",
    .size = sizeof(Perl_ios_endpoint_layer),
    .kind = PERLIO_K_RAW,
    .Pushed = ios_perlio_pushed,
    .Popped = ios_perlio_popped,
    .Binmode = PerlIOBase_binmode,
    .Fileno = PerlIOBase_fileno,
    .Read = ios_perlio_read,
    .Unread = PerlIOBase_unread,
    .Write = ios_perlio_write,
    .Seek = ios_perlio_seek_fail,
    .Tell = ios_perlio_tell_fail,
    .Close = ios_perlio_close,
    .Flush = ios_perlio_flush,
    .Fill = PerlIOBase_noop_fail,
    .Eof = PerlIOBase_eof,
    .Error = PerlIOBase_error,
    .Clearerr = PerlIOBase_clearerr,
    .Setlinebuf = PerlIOBase_setlinebuf,
};

static int
ios_perlio_attach_stream(pTHX_ PerlIO *stream,
    Perl_ios_io_context *context,
    const char *mode)
{
    SV *arg = newSViv(PTR2IV(context));
    PerlIO *result = PerlIO_push(aTHX_ stream,
        PERLIO_FUNCS_CAST(&ios_perlio_endpoint), mode, arg);

    SvREFCNT_dec(arg);
    if (result == NULL)
        return -1;

    {
        Perl_ios_endpoint_layer *layer =
            PerlIOSelf(stream, Perl_ios_endpoint_layer);
        layer->context = context;
        Perl_ios_io_context_retain(context);
    }
    return 0;
}

static PerlIO *
ios_perlio_current_stream(pTHX_ Perl_ios_io_stream stream)
{
    switch (stream) {
    case PERL_IOS_IO_STDIN:
        return PerlIO_stdin();
    case PERL_IOS_IO_STDOUT:
        return PerlIO_stdout();
    case PERL_IOS_IO_STDERR:
        return PerlIO_stderr();
    default:
        return NULL;
    }
}

int
Perl_ios_perlio_attach(pTHX_ Perl_ios_io_context *context)
{
    int stdin_attached = 0;

    if (context == NULL) {
        errno = EINVAL;
        return -1;
    }
    if (PL_known_layers == NULL
        || PerlIO_find_layer(aTHX_ "ios_endpoint", 11, 0) == NULL)
        PerlIO_define_layer(aTHX_ &ios_perlio_endpoint);
    if (Perl_ios_io_context_has_endpoint(context, PERL_IOS_IO_STDIN)) {
        if (ios_perlio_attach_stream(aTHX_ PerlIO_stdin(), context, "r") < 0)
            return -1;
        stdin_attached = 1;
    }
    if (ios_perlio_attach_stream(aTHX_ PerlIO_stdout(), context, "w") < 0) {
        if (stdin_attached)
            PerlIO_pop(aTHX_ PerlIO_stdin());
        return -1;
    }
    if (ios_perlio_attach_stream(aTHX_ PerlIO_stderr(), context, "w") < 0) {
        PerlIO_pop(aTHX_ PerlIO_stdout());
        if (stdin_attached)
            PerlIO_pop(aTHX_ PerlIO_stdin());
        return -1;
    }
    return 0;
}

int
Perl_ios_perlio_set_current_fd(
    pTHX_ Perl_ios_io_stream stream,
    int fd)
{
    Perl_ios_interpreter *identity;
    Perl_ios_io_context *context;
    int owns_fd = 0;
    int result;

    if (fd < 0) {
        errno = EINVAL;
        return -1;
    }
    identity = Perl_ios_interpreter_current();
    if (identity == NULL) {
        close(fd);
        errno = ECHILD;
        return -1;
    }
    context = Perl_ios_io_context_create();
    if (context == NULL) {
        close(fd);
        return -1;
    }
    result = Perl_ios_io_context_set_fd(context, stream, fd);
    if (result == 0)
        owns_fd = 1;
    if (result == 0)
        result = Perl_ios_interpreter_set_io_context(identity, context);
    if (result == 0
        && (PL_known_layers == NULL
            || PerlIO_find_layer(aTHX_ "ios_endpoint", 11, 0) == NULL))
        PerlIO_define_layer(aTHX_ &ios_perlio_endpoint);
    if (result == 0) {
        PerlIO *stream_handle = ios_perlio_current_stream(aTHX_ stream);

        if (stream_handle == NULL) {
            errno = EINVAL;
            result = -1;
        } else {
            result = ios_perlio_attach_stream(aTHX_ stream_handle, context,
                stream == PERL_IOS_IO_STDIN ? "r" : "w");
        }
    }
    Perl_ios_io_context_release(context);
    if (result < 0 && !owns_fd)
        close(fd);
    return result;
}

#endif
