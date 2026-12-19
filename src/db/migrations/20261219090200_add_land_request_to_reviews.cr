# Who asked for a review to be landed, and when. The landing queue reads it.
class AddLandRequestToReviews < CQL::Migration(20261219090200_i64)
  def change
    change_table :reviews do
      add_column :land_requested_at, Time, null: true
      add_column :land_requested_by, String, null: true
    end
  end
end
