-- ============================================================================
-- FIX RLS INFINITE RECURSION - RUN THIS SCRIPT
-- ============================================================================
-- This script fixes the infinite recursion in conversation_participants RLS
-- ============================================================================

-- First, ensure the helper function exists and is properly defined
CREATE OR REPLACE FUNCTION get_user_conversation_ids(user_uuid UUID)
RETURNS SETOF UUID
LANGUAGE sql
SECURITY DEFINER
STABLE
AS $$
  SELECT conversation_id FROM conversation_participants WHERE user_id = user_uuid;
$$;

-- Grant execute permission to authenticated users
GRANT EXECUTE ON FUNCTION get_user_conversation_ids(UUID) TO authenticated;

-- Create get_or_create_conversation function if not exists
CREATE OR REPLACE FUNCTION get_or_create_conversation(user1_id UUID, user2_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  conv_id UUID;
BEGIN
  -- Look for existing 1-on-1 conversation between these users
  SELECT c.id INTO conv_id
  FROM conversations c
  WHERE c.is_group = false
  AND EXISTS (
    SELECT 1 FROM conversation_participants cp1 
    WHERE cp1.conversation_id = c.id AND cp1.user_id = user1_id
  )
  AND EXISTS (
    SELECT 1 FROM conversation_participants cp2 
    WHERE cp2.conversation_id = c.id AND cp2.user_id = user2_id
  )
  AND (SELECT COUNT(*) FROM conversation_participants WHERE conversation_id = c.id) = 2
  LIMIT 1;

  -- If no existing conversation, create one
  IF conv_id IS NULL THEN
    INSERT INTO conversations (is_group) VALUES (false) RETURNING id INTO conv_id;
    INSERT INTO conversation_participants (conversation_id, user_id) VALUES (conv_id, user1_id);
    INSERT INTO conversation_participants (conversation_id, user_id) VALUES (conv_id, user2_id);
  END IF;

  RETURN conv_id;
END;
$$;

-- Grant execute permission
GRANT EXECUTE ON FUNCTION get_or_create_conversation(UUID, UUID) TO authenticated;

-- ============================================================================
-- DROP ALL EXISTING POLICIES
-- ============================================================================

-- Drop conversation_participants policies
DROP POLICY IF EXISTS "participants_select_own" ON conversation_participants;
DROP POLICY IF EXISTS "participants_insert_authenticated" ON conversation_participants;
DROP POLICY IF EXISTS "participants_update_own" ON conversation_participants;
DROP POLICY IF EXISTS "participants_delete_own" ON conversation_participants;

-- Drop conversations policies
DROP POLICY IF EXISTS "conversations_select_participant" ON conversations;
DROP POLICY IF EXISTS "conversations_insert_authenticated" ON conversations;
DROP POLICY IF EXISTS "conversations_update_participant" ON conversations;

-- Drop messages policies
DROP POLICY IF EXISTS "messages_select_participant" ON messages;
DROP POLICY IF EXISTS "messages_insert_participant" ON messages;
DROP POLICY IF EXISTS "messages_update_own" ON messages;
DROP POLICY IF EXISTS "messages_delete_own" ON messages;

-- ============================================================================
-- RECREATE POLICIES WITH FIXED LOGIC
-- ============================================================================

-- --------------------------
-- CONVERSATION PARTICIPANTS POLICIES (FIXED)
-- --------------------------

-- Users can see participants in their conversations
-- Using the SECURITY DEFINER function to avoid infinite recursion
CREATE POLICY "participants_select_own" ON conversation_participants 
  FOR SELECT USING (
    user_id = auth.uid() OR
    conversation_id IN (SELECT get_user_conversation_ids(auth.uid()))
  );

-- Authenticated users can add participants (needed for creating conversations)
CREATE POLICY "participants_insert_authenticated" ON conversation_participants 
  FOR INSERT WITH CHECK (auth.uid() IS NOT NULL);

-- Users can update their own participant record
CREATE POLICY "participants_update_own" ON conversation_participants 
  FOR UPDATE USING (user_id = auth.uid());

-- Users can remove themselves from conversations
CREATE POLICY "participants_delete_own" ON conversation_participants 
  FOR DELETE USING (user_id = auth.uid());

-- --------------------------
-- CONVERSATIONS POLICIES (FIXED)
-- --------------------------

-- Users can see conversations they participate in
CREATE POLICY "conversations_select_participant" ON conversations 
  FOR SELECT USING (id IN (SELECT get_user_conversation_ids(auth.uid())));

-- Authenticated users can create conversations
CREATE POLICY "conversations_insert_authenticated" ON conversations 
  FOR INSERT WITH CHECK (auth.uid() IS NOT NULL);

-- Users can update conversations they participate in
CREATE POLICY "conversations_update_participant" ON conversations 
  FOR UPDATE USING (id IN (SELECT get_user_conversation_ids(auth.uid())));

-- --------------------------
-- MESSAGES POLICIES (FIXED)
-- --------------------------

-- Users can see messages in their conversations
CREATE POLICY "messages_select_participant" ON messages 
  FOR SELECT USING (conversation_id IN (SELECT get_user_conversation_ids(auth.uid())));

-- Users can send messages to conversations they're in
CREATE POLICY "messages_insert_participant" ON messages 
  FOR INSERT WITH CHECK (
    auth.uid() = sender_id AND
    conversation_id IN (SELECT get_user_conversation_ids(auth.uid()))
  );

-- Users can edit their own messages
CREATE POLICY "messages_update_own" ON messages 
  FOR UPDATE USING (auth.uid() = sender_id);

-- Users can delete their own messages
CREATE POLICY "messages_delete_own" ON messages 
  FOR DELETE USING (auth.uid() = sender_id);

-- ============================================================================
-- DONE! The infinite recursion should now be fixed.
-- ============================================================================
