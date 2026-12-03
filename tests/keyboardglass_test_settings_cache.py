"""macOS Foundation test of the production getter with a framework stand-in.
This tests cache/reentry/reload behavior, not UIKit or Preferences rendering.
"""
from pathlib import Path
import subprocess,tempfile
P=Path(__file__).resolve().parents[1]
s=(P/'iOS27Animations/Prefs/KeyboardGlassController.m').read_text()
s=s.replace('CG27KeyboardGlassController','NGCacheTest')
getter=s[s.index('- (void)setSpecifiers:(NSMutableArray *)rows {'):s.index('- (id)readPreferenceValue:(PSSpecifier *)specifier {')]
prefix=r'''#import <Foundation/Foundation.h>
@interface PSListController : NSObject
@property(nonatomic,strong) NSArray *stored;
@property(nonatomic,strong) NSMutableArray *rows;
@property(nonatomic,assign) NSInteger loads;
- (NSArray *)specifiers;
- (void)setSpecifiers:(NSMutableArray *)rows;
- (void)reloadSpecifiers;
- (NSInteger)numberOfGroups;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target bundle:(NSBundle *)bundle;
@end
@implementation PSListController
- (NSArray *)specifiers { return self.stored; }
- (void)setSpecifiers:(NSMutableArray *)rows {
 self.stored=rows;
 NSCAssert([self specifiers]==rows,@"setter reentry lost cache");
}
- (void)reloadSpecifiers { [self setSpecifiers:nil]; (void)[self specifiers]; }
- (NSInteger)numberOfGroups {
 NSInteger count=0;for(NSDictionary *row in self.stored) if([row[@"cell"] isEqual:@"PSGroupCell"]) count++;
 return count;
}
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target { self.loads++;return self.rows; }
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target bundle:(NSBundle *)bundle { self.loads++;return self.rows; }
@end
@interface NGCacheTest : PSListController
@property(nonatomic,strong) NSMutableArray *ngSpecifiers;
@property(nonatomic,assign) BOOL ngLoading;
- (NSBundle *)bundle;
- (void)ngRebuildSpecifierState;
@end
@implementation NGCacheTest
- (NSBundle *)bundle { return NSBundle.mainBundle; }
'''
suffix=r'''
@end
int main(int argc,const char *argv[]) {
 @autoreleasepool {
  NSCAssert(argc==2,@"root argument required");
  NSDictionary *root=[NSDictionary dictionaryWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
  NGCacheTest *controller=[NGCacheTest new];controller.rows=root[@"items"];
  NSCAssert(controller.rows.count==6,@"input rows missing");
  NSCAssert(controller.specifiers.count==6,@"getter missing rows");
  NSCAssert(controller.stored.count==6,@"superclass storage not initialized");
  NSCAssert(controller.numberOfGroups==2,@"group state missing");
  NSCAssert(controller.specifiers.count==6 && controller.loads==1,@"cache did not stick");
  controller.ngSpecifiers=nil;
  NSCAssert(controller.specifiers.count==6 && controller.loads==2,@"reload did not repopulate");
  NSCAssert(!controller.ngLoading,@"reentry guard stuck");
  [controller setSpecifiers:nil];
  NSCAssert(controller.ngSpecifiers==nil && controller.stored==nil,@"framework invalidation not mirrored");
  NSCAssert(controller.specifiers.count==6 && controller.loads==3,@"resume getter did not reload");
  for (int cycle=0;cycle<10;cycle++) {
   [controller ngRebuildSpecifierState];
   NSCAssert(controller.stored.count==6 && controller.numberOfGroups==2,@"foreground rebuild blank");
  }
  NSCAssert(controller.loads==13 && !controller.ngLoading,@"foreground reentry or duplicate loads");
  NSLog(@"PASS: production getter caches 6 rows, synchronizes 2 groups, handles setter reentry and reload. Framework stand-in; not UIKit validation.");
 }
 return 0;
}
'''
with tempfile.TemporaryDirectory() as t:
 f=Path(t)/'cache.m';exe=Path(t)/'cache';f.write_text(prefix+getter+suffix)
 subprocess.run(['xcrun','clang','-fobjc-arc','-Wall','-Wextra','-Werror','-Wno-deprecated-declarations','-framework','Foundation',str(f),'-o',str(exe)],check=True)
 subprocess.run([str(exe),str(P/'iOS27Animations/Prefs/Resources/KeyboardGlass.plist')],check=True)
