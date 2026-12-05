#pragma once
#import "ApplicationHookScope.h"

// Read only: no responder, input text, keyboard selection, or proxy is changed.
// Unknown ABI/mode fails closed; primaryLanguage is NOT a provider identifier.
static BOOL NGInputModeChanging;
static inline BOOL NGModeObjectGetter(Class cls,SEL selector) {
    Method method=class_getInstanceMethod(cls,selector);
    if(!method || method_getNumberOfArguments(method)!=2)return NO;
    char *type=method_copyReturnType(method);
    BOOL valid=type && type[0]=='@';free(type);return valid;
}
static inline BOOL NGSystemKeyboardMode(void) {
    if(NGInputModeChanging || !NSThread.isMainThread || !NGAllowsApplicationHooks())return NO;
    @try {
        Class cls=NSClassFromString(@"UIKeyboardInputModeController");
        SEL shared=NSSelectorFromString(@"sharedInputModeController");
        SEL current=NSSelectorFromString(@"currentInputMode");
        SEL extension=NSSelectorFromString(@"isExtensionInputMode");
        if(!cls || !NGModeObjectGetter(object_getClass(cls),shared))return NO;
        id controller=((id(*)(id,SEL))objc_msgSend)(cls,shared);
        if(!controller || !NGModeObjectGetter(object_getClass(controller),current))return NO;
        id mode=((id(*)(id,SEL))objc_msgSend)(controller,current);
        if(!mode)return NO;
        Method method=class_getInstanceMethod(object_getClass(mode),extension);
        if(!method || method_getNumberOfArguments(method)!=2)return NO;
        char *type=method_copyReturnType(method);
        BOOL valid=type && strcmp(type,@encode(BOOL))==0;free(type);
        if(!valid)return NO;
        return !((BOOL(*)(id,SEL))objc_msgSend)(mode,extension);
    } @catch(__unused NSException *exception) {return NO;}
}
