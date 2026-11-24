// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'anime_entry.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class AnimeEntryAdapter extends TypeAdapter<AnimeEntry> {
  @override
  final typeId = 100;

  @override
  AnimeEntry read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return AnimeEntry(
      key: fields[0] as String,
      bangumiId: (fields[1] as num).toInt(),
      titleCn: fields[2] as String,
      titleOriginal: fields[3] as String,
      coverUrl: fields[4] == null ? '' : fields[4] as String,
      coverLocalPath: fields[5] == null ? '' : fields[5] as String,
      airDate: fields[6] == null ? '' : fields[6] as String,
      airWeekday: fields[7] == null ? 0 : (fields[7] as num).toInt(),
      score: fields[8] == null ? 0 : (fields[8] as num).toDouble(),
      votes: fields[9] == null ? 0 : (fields[9] as num).toInt(),
      votesCount: fields[10] == null
          ? const []
          : (fields[10] as List).cast<int>(),
      rank: fields[11] == null ? 0 : (fields[11] as num).toInt(),
      summary: fields[12] == null ? '' : fields[12] as String,
      tags: fields[13] == null ? const [] : (fields[13] as List).cast<String>(),
      personalTags: fields[32] == null
          ? const []
          : (fields[32] as List).cast<String>(),
      aliases: fields[14] == null
          ? const []
          : (fields[14] as List).cast<String>(),
      info: fields[15] == null ? '' : fields[15] as String,
      startDate: fields[17] == null ? '' : fields[17] as String,
      finishDate: fields[18] == null ? '' : fields[18] as String,
      favorite: fields[19] == null ? false : fields[19] as bool,
      memory: fields[20] == null ? '' : fields[20] as String,
      shortReview: fields[21] == null ? '' : fields[21] as String,
      reviews: fields[26] == null
          ? const []
          : (fields[26] as List).cast<ReviewBubble>(),
      personalRating: fields[27] == null ? -1 : (fields[27] as num).toDouble(),
      approxYear: fields[28] == null ? 0 : (fields[28] as num).toInt(),
      approxMonth: fields[30] == null ? 0 : (fields[30] as num).toInt(),
      approxDay: fields[31] == null ? 0 : (fields[31] as num).toInt(),
      finishApproxYear: fields[33] == null ? 0 : (fields[33] as num).toInt(),
      finishApproxMonth: fields[34] == null ? 0 : (fields[34] as num).toInt(),
      finishApproxDay: fields[35] == null ? 0 : (fields[35] as num).toInt(),
      customSortValue: fields[29] == null ? 0 : (fields[29] as num).toInt(),
      source: fields[22] == null ? 'bangumi' : fields[22] as String,
      createdAt: fields[23] == null ? 0 : (fields[23] as num).toInt(),
      updatedAt: fields[24] == null ? 0 : (fields[24] as num).toInt(),
      statusUpdatedAt: fields[25] == null ? 0 : (fields[25] as num).toInt(),
    )..statusValue = (fields[16] as num).toInt();
  }

  @override
  void write(BinaryWriter writer, AnimeEntry obj) {
    writer
      ..writeByte(36)
      ..writeByte(0)
      ..write(obj.key)
      ..writeByte(1)
      ..write(obj.bangumiId)
      ..writeByte(2)
      ..write(obj.titleCn)
      ..writeByte(3)
      ..write(obj.titleOriginal)
      ..writeByte(4)
      ..write(obj.coverUrl)
      ..writeByte(5)
      ..write(obj.coverLocalPath)
      ..writeByte(6)
      ..write(obj.airDate)
      ..writeByte(7)
      ..write(obj.airWeekday)
      ..writeByte(8)
      ..write(obj.score)
      ..writeByte(9)
      ..write(obj.votes)
      ..writeByte(10)
      ..write(obj.votesCount)
      ..writeByte(11)
      ..write(obj.rank)
      ..writeByte(12)
      ..write(obj.summary)
      ..writeByte(13)
      ..write(obj.tags)
      ..writeByte(14)
      ..write(obj.aliases)
      ..writeByte(15)
      ..write(obj.info)
      ..writeByte(16)
      ..write(obj.statusValue)
      ..writeByte(17)
      ..write(obj.startDate)
      ..writeByte(18)
      ..write(obj.finishDate)
      ..writeByte(19)
      ..write(obj.favorite)
      ..writeByte(20)
      ..write(obj.memory)
      ..writeByte(21)
      ..write(obj.shortReview)
      ..writeByte(22)
      ..write(obj.source)
      ..writeByte(23)
      ..write(obj.createdAt)
      ..writeByte(24)
      ..write(obj.updatedAt)
      ..writeByte(25)
      ..write(obj.statusUpdatedAt)
      ..writeByte(26)
      ..write(obj.reviews)
      ..writeByte(27)
      ..write(obj.personalRating)
      ..writeByte(28)
      ..write(obj.approxYear)
      ..writeByte(29)
      ..write(obj.customSortValue)
      ..writeByte(30)
      ..write(obj.approxMonth)
      ..writeByte(31)
      ..write(obj.approxDay)
      ..writeByte(32)
      ..write(obj.personalTags)
      ..writeByte(33)
      ..write(obj.finishApproxYear)
      ..writeByte(34)
      ..write(obj.finishApproxMonth)
      ..writeByte(35)
      ..write(obj.finishApproxDay);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnimeEntryAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
