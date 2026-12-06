class Lead {
  String title;
  String phone;
  String emails;
  String website;
  String category;
  String address;
  String rating;
  String reviewCount;
  String instagram;
  String facebook;
  String linkedin;
  String tiktok;
  String youtube;
  String x;
  String fbPixel;
  String googleAdsTag;
  String analytics;
  String cms;
  String mobileFriendly;
  String fetchStatus;
  String placeId;
  int intentScore;

  Lead({
    this.title = '',
    this.phone = '',
    this.emails = '',
    this.website = '',
    this.category = '',
    this.address = '',
    this.rating = '',
    this.reviewCount = '',
    this.instagram = '',
    this.facebook = '',
    this.linkedin = '',
    this.tiktok = '',
    this.youtube = '',
    this.x = '',
    this.fbPixel = '',
    this.googleAdsTag = '',
    this.analytics = '',
    this.cms = '',
    this.mobileFriendly = '',
    this.fetchStatus = '',
    this.placeId = '',
    this.intentScore = 0,
  });

  static const List<String> csvHeaders = [
    'title',
    'phone',
    'emails',
    'website',
    'category',
    'address',
    'review_rating',
    'review_count',
    'instagram',
    'facebook',
    'linkedin',
    'tiktok',
    'youtube',
    'x',
    'fb_pixel',
    'google_ads_tag',
    'analytics',
    'cms',
    'mobile_friendly',
    'intent_score',
    'website_fetch_status',
    'place_id',
  ];

  List<String> toCsvRow() {
    return [
      title,
      phone,
      emails,
      website,
      category,
      address,
      rating,
      reviewCount,
      instagram,
      facebook,
      linkedin,
      tiktok,
      youtube,
      x,
      fbPixel,
      googleAdsTag,
      analytics,
      cms,
      mobileFriendly,
      intentScore.toString(),
      fetchStatus,
      placeId,
    ];
  }
}
