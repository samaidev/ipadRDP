#import <Foundation/Foundation.h>

// One saved remote computer (standard RDP target).
@interface Bookmark : NSObject

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *host;
@property (nonatomic, assign) NSInteger port;          // default 3389
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, copy) NSString *domain;
@property (nonatomic, assign) BOOL clipboardEnabled;   // default YES
@property (nonatomic, assign) BOOL acceptCertificate;  // default YES

- (instancetype)initWithDictionary:(NSDictionary *)dict;
- (NSDictionary *)dictionary;
- (NSString *)displayName;

+ (NSArray *)loadAll;
+ (void)saveAll:(NSArray *)bookmarks;

@end
