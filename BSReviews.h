#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BSReviewSort) {
	BSReviewSortRecent,    // en yeni
	BSReviewSortHelpful,   // en faydalı
};

// Apple'ın müşteri yorumları akışı (iTunes RSS): herhangi bir ülkenin App Store'undaki yorumlar.
// Sayfa başına en fazla 50 yorum, en fazla 10 sayfa (Apple'ın sınırı).
// Her yorum: id, author, title, body, rating (NSNumber 1–5), version, date (NSDate), voteSum, voteCount.
@interface BSReviews : NSObject

+ (void)fetchReviewsForAppId:(long long)appId
                     country:(NSString *)country
                        sort:(BSReviewSort)sort
                        page:(NSUInteger)page
                  completion:(void (^)(NSArray<NSDictionary *> * _Nullable reviews, NSString * _Nullable errorMessage))completion;

+ (NSUInteger)maxPages;

// Yıldız ve yorumu BaklavaStore içinden, cihazdaki App Store oturumuyla (Apple ID) Apple'a gönderir.
// title ve body boşsa yalnızca yıldız verilir. nickname yalnızca hesap ilk kez yorum yazıyorsa gerekir.
// Yorum hesabın ülkesinin App Store'unda, Apple'ın incelemesinden sonra görünür. completion ana thread'de.
+ (void)submitReviewForAppId:(long long)appId
                      rating:(NSInteger)rating
                       title:(NSString *)title
                        body:(NSString *)body
                    nickname:(nullable NSString *)nickname
                  completion:(void (^)(BOOL ok, NSString * _Nullable message))completion;

// Bu cihazdan gönderilen son yorum (rating, title, body, nickname, date); yoksa nil
+ (nullable NSDictionary *)myReviewForAppId:(long long)appId;

// App Store'un "Yorum yaz" ekranını açar (yıldız ve yorum; cihazdaki Apple ID ile).
+ (void)openWriteReviewForAppId:(long long)appId completion:(void (^ _Nullable)(BOOL opened))completion;

// "★★★★☆"
+ (NSString *)starsForRating:(double)rating;

@end

NS_ASSUME_NONNULL_END
