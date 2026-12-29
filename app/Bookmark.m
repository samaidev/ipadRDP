#import "Bookmark.h"

static NSString *const kBookmarksKey = @"bookmarks";

@implementation Bookmark

- (instancetype)init {
    self = [super init];
    if (self) {
        _name = @"";
        _host = @"";
        _port = 3389;
        _username = @"";
        _password = @"";
        _domain = @"";
        _clipboardEnabled = YES;
        _acceptCertificate = YES;
    }
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    self = [super init];
    if (self && [dict isKindOfClass:[NSDictionary class]]) {
        self.name = [dict[@"name"] isKindOfClass:[NSString class]] ? dict[@"name"] : @"";
        self.host = [dict[@"host"] isKindOfClass:[NSString class]] ? dict[@"host"] : @"";
        NSNumber *port = dict[@"port"];
        self.port = [port isKindOfClass:[NSNumber class]] ? port.integerValue : 3389;
        if (self.port < 1 || self.port > 65535)
            self.port = 3389;
        self.username = [dict[@"username"] isKindOfClass:[NSString class]] ? dict[@"username"] : @"";
        self.password = [dict[@"password"] isKindOfClass:[NSString class]] ? dict[@"password"] : @"";
        self.domain = [dict[@"domain"] isKindOfClass:[NSString class]] ? dict[@"domain"] : @"";
        NSNumber *clip = dict[@"clipboard"];
        self.clipboardEnabled = [clip isKindOfClass:[NSNumber class]] ? clip.boolValue : YES;
        NSNumber *cert = dict[@"acceptCertificate"];
        self.acceptCertificate = [cert isKindOfClass:[NSNumber class]] ? cert.boolValue : YES;
    }
    return self;
}

- (NSDictionary *)dictionary {
    return @{
        @"name": self.name ?: @"",
        @"host": self.host ?: @"",
        @"port": @(self.port),
        @"username": self.username ?: @"",
        @"password": self.password ?: @"",
        @"domain": self.domain ?: @"",
        @"clipboard": @(self.clipboardEnabled),
        @"acceptCertificate": @(self.acceptCertificate),
    };
}

- (NSString *)displayName {
    NSString *name = [self.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return name.length > 0 ? name : self.host;
}

+ (NSArray *)loadAll {
    NSArray *raw = [[NSUserDefaults standardUserDefaults] objectForKey:kBookmarksKey];
    NSMutableArray *result = [NSMutableArray array];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id item in raw) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                Bookmark *b = [[Bookmark alloc] initWithDictionary:item];
                if (b)
                    [result addObject:b];
            }
        }
    }
    return result;
}

+ (void)saveAll:(NSArray *)bookmarks {
    NSMutableArray *raw = [NSMutableArray array];
    for (Bookmark *b in bookmarks)
        [raw addObject:[b dictionary]];
    [[NSUserDefaults standardUserDefaults] setObject:raw forKey:kBookmarksKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end
