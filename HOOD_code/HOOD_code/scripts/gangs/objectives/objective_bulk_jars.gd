class_name ObjectiveBulkJars
extends GangObjective

## A row of Bones's bulk jar order ([BulkOrder]). No event moves it: the
## count and the deadline live on the order's terms, [Gangs] draws the rows
## from them, and the hand-in at Bones ([method Gangs.server_bulk_hand_in])
## finishes the whole job at once.
