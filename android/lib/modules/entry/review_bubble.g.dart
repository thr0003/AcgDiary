// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'review_bubble.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ReviewBubbleAdapter extends TypeAdapter<ReviewBubble> {
  @override
  final typeId = 102;

  @override
  ReviewBubble read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ReviewBubble(
      id: fields[0] as String,
      date: fields[1] as String,
      text: fields[2] == null ? '' : fields[2] as String,
    );
  }

  @override
  void write(BinaryWriter writer, ReviewBubble obj) {
    writer
      ..writeByte(3)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.date)
      ..writeByte(2)
      ..write(obj.text);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReviewBubbleAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
