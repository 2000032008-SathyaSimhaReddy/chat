import { createClient } from "@/lib/supabase/server"
import { redirect, notFound } from "next/navigation"
import { ChatRoom } from "@/components/chat-room"
import type { Profile, Message, ConversationParticipant } from "@/lib/types"

export default async function ChatPage({
  params,
}: {
  params: Promise<{ id: string }>
}) {
  const { id: conversationId } = await params
  const supabase = await createClient()
  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) redirect("/auth/login")

  const { data: currentProfile } = await supabase.from("profiles").select("*").eq("id", user.id).single()

  if (!currentProfile) redirect("/profile/setup")

  let conversation = null
  let participants: (ConversationParticipant & { profile: Profile })[] = []
  let messages: (Message & { sender: Profile })[] = []
  let isParticipant = false

  try {
    // First check if user is part of conversation using RPC
    const { data: userConvIds } = await supabase.rpc("get_user_conversation_ids", { user_uuid: user.id })

    if (userConvIds && userConvIds.includes(conversationId)) {
      isParticipant = true
    } else {
      // Fallback check
      const { data: participation } = await supabase
        .from("conversation_participants")
        .select("*")
        .eq("conversation_id", conversationId)
        .eq("user_id", user.id)
        .single()

      isParticipant = !!participation
    }

    if (!isParticipant) {
      notFound()
    }

    // Get conversation details
    const { data: convData, error: convError } = await supabase
      .from("conversations")
      .select("*")
      .eq("id", conversationId)
      .single()

    if (convError || !convData) {
      console.log("[v0] Error fetching conversation:", convError)
      notFound()
    }

    conversation = convData

    // Get all participants
    const { data: participantsData } = await supabase
      .from("conversation_participants")
      .select(`
        *,
        profile:profiles(*)
      `)
      .eq("conversation_id", conversationId)

    if (participantsData) {
      participants = participantsData as (ConversationParticipant & { profile: Profile })[]
    }

    // Get messages
    const { data: messagesData } = await supabase
      .from("messages")
      .select(`
        *,
        sender:profiles(*)
      `)
      .eq("conversation_id", conversationId)
      .order("created_at", { ascending: true })
      .limit(100)

    if (messagesData) {
      messages = messagesData as (Message & { sender: Profile })[]
    }
  } catch (error) {
    console.log("[v0] Error in chat page:", error)
    notFound()
  }

  const otherParticipant = participants?.find((p) => p.user_id !== user.id)?.profile as Profile | undefined

  return (
    <ChatRoom
      conversationId={conversationId}
      currentUser={currentProfile as Profile}
      otherUser={otherParticipant}
      isGroup={conversation?.is_group || false}
      groupName={conversation?.name || null}
      initialMessages={messages}
      participants={participants}
    />
  )
}
