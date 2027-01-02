enum IndustryType {
  general('general', 'نشاط عام / حر'),
  roastery('roastery', 'محمصة / بن ومكسرات'),
  mobileShop('mobile_shop', 'متجر موبايلات وإكسسوارات'),
  laptopComputer('laptop_computer', 'متجر لابتوبات وكمبيوتر'),
  homeAppliances('home_appliances', 'أدوات منزلية وكهربائية'),
  supermarket('supermarket', 'سوبر ماركت / بقالة'),
  apparelFootwear('apparel_footwear', 'ألبسة وأحذية'),
  pharmacy('pharmacy', 'صيدلية ومستلزمات طبية'),
  buildingMaterials('building_materials', 'مواد بناء وخردوات');

  final String code;
  final String labelAr;
  const IndustryType(this.code, this.labelAr);

  static IndustryType fromCode(String? code) {
    return IndustryType.values.firstWhere(
      (e) => e.code == code,
      orElse: () => IndustryType.general,
    );
  }
}
