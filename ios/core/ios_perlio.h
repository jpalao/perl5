#ifndef PERL_IOS_PERLIO_H
#define PERL_IOS_PERLIO_H

#include "../../EXTERN.h"
#include "../../perl.h"
#include "ios_interpreter_io.h"

#if defined(PERL_IOS) && defined(USE_ITHREADS) && defined(HAS_PSEUDOFORK)

int
Perl_ios_perlio_attach(pTHX_ Perl_ios_io_context *context);

int
Perl_ios_perlio_set_current_fd(
    pTHX_ Perl_ios_io_stream stream,
    int fd);

#endif

#endif
