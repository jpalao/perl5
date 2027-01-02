//
//  NativeMethods.h
//  ios
//
//  Copyright (c) 2004 Sherm Pendley. All rights reserved.
//

#import <Foundation/Foundation.h>

extern void* CBYield(double ti);
extern void* CBRunPerl(char * json);
extern int CBRunPerlSystem(void *context, const char *program, int argc, char **argv);
extern void* CBRunPerlCaptureStdout (char * json);
