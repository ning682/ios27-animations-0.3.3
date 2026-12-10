#pragma once
#import "ApplicationHookScope.h"

// Read only: no responder, input text, keyboard selection, or proxy is changed.
// Unknown ABI/mode fails closed; primaryLanguage is NOT a provider identifier.
static BOOL NGInputModeChanging;
static inline BOOL NGModeObjectGetter(Class cls,SEL selector) {
    Method method=class_getInstanceMethod(cls,selector);
    if(!method || method_getNumberOfArguments(method)!=2)return NO;
    char type[8]={0};
    method_getReturnType(method,type,sizeof(type));
    return type[0]=='@';
}
static inline BOOL NGSystemKeyboardMode(void) {
    if(NGInputModeChanging || !NSThread.isMainThread || !NGAllowsApplicationHooks())return NO;
    Class ks17Gate=NSClassFromString(@"I27KS17RuntimeGate");
    if(ks17Gate && ((BOOL(*)(id,SEL))objc_msgSend)(ks17Gate,sel_registerName("isEnabled")))return NO;
    @try {
        static Class cls;
        static SEL shared,current,extension;
        if(!cls)cls=NSClassFromString(@"UIKeyboardInputModeController");
        if(!shared){
            shared=NSSelectorFromString(@"sharedInputModeController");
            current=NSSelectorFromString(@"currentInputMode");
            extension=NSSelectorFromString(@"isExtensionInputMode");
        }
        if(!cls || !NGModeObjectGetter(object_getClass(cls),shared))return NO;
        id controller=((id(*)(id,SEL))objc_msgSend)(cls,shared);
        if(!controller || !NGModeObjectGetter(object_getClass(controller),current))return NO;
        id mode=((id(*)(id,SEL))objc_msgSend)(controller,current);
        if(!mode)return NO;
        Method method=class_getInstanceMethod(object_getClass(mode),extension);
        if(!method || method_getNumberOfArguments(method)!=2)return NO;
        char type[16]={0};
        method_getReturnType(method,type,sizeof(type));
        if(strcmp(type,@encode(BOOL))!=0)return NO;
        return !((BOOL(*)(id,SEL))objc_msgSend)(mode,extension);
    } @catch(__unused NSException *exception) {return NO;}
}
