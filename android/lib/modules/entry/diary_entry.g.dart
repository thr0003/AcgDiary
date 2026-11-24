// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'diary_entry.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class DiaryEntryAdapter extends TypeAdapter<DiaryEntry> {
  @override
  final typeId = 101;

  @override
  DiaryEntry read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return DiaryEntry(
      id: fields[0] as String,
      title: fields[1] as String,
      content: fields[2] as String,
      date: fields[3] as String,
      animeKey: fields[4] == null ? '' : fields[4] as String,
      animeKeys: fields[9] == null
          ? const []
          : (fields[9] as List).cast<String>(),
      images: fields[10] == null
          ? const []
          : (fields[10] as List).cast<String>(),
      createdAt: fields[5] == null ? 0 : (fields[5] as num).toInt(),
      updatedAt: fields[6] == null ? 0 : (fields[6] as num).toInt(),
      startedAt: fields[7] == null ? 0 : (fields[7] as num).toInt(),
      finishedAt: fields[8] == null ? 0 : (fields[8] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, DiaryEntry obj) {
    writer
      ..writeByte(11)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.title)
      ..writeByte(2)
      ..write(obj.content)
      ..writeByte(3)
      ..write(obj.date)
      ..writeByte(4)
      ..write(obj.animeKey)
      ..writeByte(5)
      ..write(obj.createdAt)
      ..writeByte(6)
      ..write(obj.updatedAt)
      ..writeByte(7)
      ..write(obj.startedAt)
      ..writeByte(8)
      ..write(obj.finishedAt)
      ..writeByte(9)
      ..write(obj.animeKeys)
      ..writeByte(10)
      ..write(obj.images);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiaryEntryAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
